// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: Apache-2.0

// Marionette Keys' privileged helper. launchd runs it as root when the app connects, and it does
// one thing: `pmset -a disablesleep`, which keeps the Mac awake with the lid closed. Sleep is
// disabled only while a connection that asked for it stays open, so quitting or crashing the app
// gives the Mac its sleep back.

import Foundation
import os

private let log = Logger(subsystem: PowerHelper.machServiceName, category: "helper")

/// Which open connections want sleep off; touched only on its own queue.
private final class SleepState: @unchecked Sendable {
    private let queue = DispatchQueue(label: "SleepState")
    private var requesters = Set<ObjectIdentifier>()
    private var disabled = false

    func set(_ wanted: Bool, for connection: ObjectIdentifier) -> Bool {
        queue.sync {
            if wanted { requesters.insert(connection) } else { requesters.remove(connection) }
            return apply()
        }
    }

    func forget(_ connection: ObjectIdentifier) {
        queue.sync {
            requesters.remove(connection)
            _ = apply()
        }
    }

    /// Sleep is left disabled by an earlier run that ended without turning it back on.
    func reset() {
        queue.sync { _ = Self.runPmset(disable: false) }
    }

    private func apply() -> Bool {
        let wanted = !requesters.isEmpty
        guard wanted != disabled else { return true }
        let ok = Self.runPmset(disable: wanted)
        if ok { disabled = wanted }
        return ok
    }

    private static func runPmset(disable: Bool) -> Bool {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/pmset")
        process.arguments = ["-a", "disablesleep", disable ? "1" : "0"]
        do {
            try process.run()
            process.waitUntilExit()
        } catch {
            log.error("pmset failed to start: \(error.localizedDescription, privacy: .public)")
            return false
        }
        let ok = process.terminationStatus == 0
        log.notice("disablesleep \(disable ? 1 : 0, privacy: .public): \(ok ? "ok" : "failed", privacy: .public)")
        return ok
    }
}

private final class SleepController: NSObject, PowerHelperProtocol, @unchecked Sendable {
    private let state: SleepState
    private let connection: ObjectIdentifier

    init(state: SleepState, connection: ObjectIdentifier) {
        self.state = state
        self.connection = connection
    }

    func setSleepDisabled(_ disabled: Bool, reply: @escaping @Sendable (Bool) -> Void) {
        reply(state.set(disabled, for: connection))
    }
}

private final class ListenerDelegate: NSObject, NSXPCListenerDelegate, @unchecked Sendable {
    let state = SleepState()

    func listener(_ listener: NSXPCListener, shouldAcceptNewConnection connection: NSXPCConnection) -> Bool {
        // Only Marionette Keys, signed by its own team, may ask.
        connection.setCodeSigningRequirement(PowerHelper.appRequirement)
        let id = ObjectIdentifier(connection)
        connection.exportedInterface = NSXPCInterface(with: PowerHelperProtocol.self)
        connection.exportedObject = SleepController(state: state, connection: id)
        let ended: @Sendable () -> Void = { [state, self] in
            state.forget(id)
            self.connectionEnded(id)
        }
        connection.invalidationHandler = ended
        connection.interruptionHandler = ended
        open.sync { _ = connections.insert(id) }
        connection.resume()
        return true
    }

    private let open = DispatchQueue(label: "connections")
    private var connections = Set<ObjectIdentifier>()

    /// With no app left to serve, the helper quits: launchd starts it again on the next connection,
    /// from the app's current copy.
    private func connectionEnded(_ id: ObjectIdentifier) {
        let idle = open.sync { connections.remove(id); return connections.isEmpty }
        guard idle else { return }
        log.notice("no connections left, quitting")
        exit(0)
    }
}

private let delegate = ListenerDelegate()
delegate.state.reset()
private let listener = NSXPCListener(machServiceName: PowerHelper.machServiceName)
listener.delegate = delegate
listener.resume()
log.notice("listening")
dispatchMain()
