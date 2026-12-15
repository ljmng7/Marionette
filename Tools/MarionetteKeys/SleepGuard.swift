// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: Apache-2.0

import AppKit
import ServiceManagement

/// Keeps the Mac awake, lid closed included, through the privileged helper.
///
/// An app cannot stop lid-close sleep itself: that takes `pmset disablesleep`, which takes root. The
/// helper is a launchd daemon the person allows once under Login Items. Sleep stays off only while
/// this app's connection to it is open, so quitting the app turns sleep back on.
@MainActor
final class SleepGuard {
    enum State {
        case off
        /// The helper is registered but waits for the person to allow it in System Settings.
        case needsApproval
        case on
        case failed
    }

    private(set) var state: State = .off
    var onChange: (() -> Void)?

    private let service = SMAppService.daemon(plistName: PowerHelper.plistName)
    private var connection: NSXPCConnection?
    private var wanted = false
    private var approvalTimer: Timer?

    var isWanted: Bool { wanted }

    func setWanted(_ on: Bool) {
        wanted = on
        if on {
            enable(openSettingsIfNeeded: true)
        } else {
            stopApprovalPolling()
            dropConnection()
            update(.off)
        }
    }

    func openLoginItemsSettings() {
        SMAppService.openSystemSettingsLoginItems()
    }

    private func enable(openSettingsIfNeeded: Bool) {
        if service.status != .enabled {
            if service.status != .requiresApproval {
                do {
                    try service.register()
                } catch {
                    // Registering a daemon that still needs approval reports an error too.
                    log.notice("helper register: \(error.localizedDescription, privacy: .public)")
                }
            }
            switch service.status {
            case .enabled:
                break
            case .requiresApproval:
                if openSettingsIfNeeded { openLoginItemsSettings() }
                update(.needsApproval)
                beginApprovalPolling()
                return
            default:
                update(.failed)
                return
            }
        }
        stopApprovalPolling()
        request()
    }

    private func request() {
        let connection = connection ?? makeConnection()
        let proxy = connection.remoteObjectProxyWithErrorHandler { [weak self] error in
            Task { @MainActor [weak self] in
                log.error("helper unreachable: \(error.localizedDescription, privacy: .public)")
                if self?.wanted == true { self?.update(.failed) }
            }
        } as? PowerHelperProtocol
        proxy?.setSleepDisabled(true) { [weak self] ok in
            Task { @MainActor [weak self] in
                guard let self, self.wanted else { return }
                self.update(ok ? .on : .failed)
            }
        }
    }

    private func makeConnection() -> NSXPCConnection {
        let connection = NSXPCConnection(machServiceName: PowerHelper.machServiceName, options: .privileged)
        connection.setCodeSigningRequirement(PowerHelper.helperRequirement)
        connection.remoteObjectInterface = NSXPCInterface(with: PowerHelperProtocol.self)
        // The helper forgets a closed connection and lets the Mac sleep again, so a lost one is
        // replaced and asked again while sleep is still wanted.
        let lost: @Sendable () -> Void = { [weak self] in
            Task { @MainActor [weak self] in self?.connectionLost() }
        }
        connection.interruptionHandler = lost
        connection.invalidationHandler = lost
        connection.resume()
        self.connection = connection
        return connection
    }

    private func connectionLost() {
        guard connection != nil else { return }
        connection?.invalidate()
        connection = nil
        guard wanted else { return }
        update(.failed)
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(2))
            guard let self, self.wanted, self.connection == nil else { return }
            self.enable(openSettingsIfNeeded: false)
        }
    }

    private func dropConnection() {
        let old = connection
        connection = nil
        old?.invalidate()
    }

    private func beginApprovalPolling() {
        guard approvalTimer == nil else { return }
        approvalTimer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.wanted else { return }
                if self.service.status == .enabled { self.enable(openSettingsIfNeeded: false) }
            }
        }
    }

    private func stopApprovalPolling() {
        approvalTimer?.invalidate()
        approvalTimer = nil
    }

    private func update(_ new: State) {
        state = new
        onChange?()
    }
}
