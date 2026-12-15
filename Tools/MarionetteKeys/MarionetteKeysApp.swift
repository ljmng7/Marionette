// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: Apache-2.0

import AppKit
import ApplicationServices
import ServiceManagement

/// Menu bar helper that translates remote Screen Sharing keys from Marionette into native Mac
/// keyboard actions (F1–F12 media/system keys, fn / Globe, and 中/英 Caps Lock).
@main
@MainActor
final class MarionetteKeysApp: NSObject, NSApplicationDelegate {
    private let eventTap = RemoteKeyEventTap()
    private var statusItem: NSStatusItem!
    private var statusMenuItem: NSMenuItem!
    private let statusRow = StatusRowView()
    private var accessibilityMenuItem: NSMenuItem!
    private var pauseMenuItem: NSMenuItem!
    private var launchAtLoginMenuItem: NSMenuItem!
    private var preventSleepMenuItem: NSMenuItem!
    private var permissionTimer: Timer?
    private let sleepGuard = SleepGuard()
    private static let preventsSleepKey = "PreventsSleep"

    static func main() {
        let app = NSApplication.shared
        let delegate = MarionetteKeysApp()
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        app.run()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        buildMenuBar()
        log.notice("launched, Accessibility allowed: \(AXIsProcessTrusted(), privacy: .public)")
        if AXIsProcessTrusted() {
            startWatching()
        } else {
            // Prompt once on launch if Accessibility hasn't been granted yet, then poll until the
            // user enables it in System Settings so no manual relaunch is required.
            promptForAccessibility()
            beginPermissionPolling()
        }
        sleepGuard.onChange = { [weak self] in self?.refreshMenu() }
        sleepGuard.setWanted(UserDefaults.standard.bool(forKey: Self.preventsSleepKey))
        refreshMenu()
    }

    func applicationWillTerminate(_ notification: Notification) {
        sleepGuard.setWanted(false)
        permissionTimer?.invalidate()
        eventTap.stop()
    }

    private func buildMenuBar() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        let menu = NSMenu()

        // A view rather than a title, so the line reads in the primary colour and cannot be chosen.
        statusMenuItem = NSMenuItem(title: "", action: nil, keyEquivalent: "")
        statusMenuItem.view = statusRow
        menu.addItem(statusMenuItem)

        accessibilityMenuItem = NSMenuItem(
            title: "打开辅助功能设置…",
            action: #selector(openAccessibilitySettings),
            keyEquivalent: ""
        )
        accessibilityMenuItem.target = self
        menu.addItem(accessibilityMenuItem)

        pauseMenuItem = NSMenuItem(title: "暂停", action: #selector(togglePause), keyEquivalent: "")
        pauseMenuItem.target = self
        menu.addItem(pauseMenuItem)

        menu.addItem(.separator())

        launchAtLoginMenuItem = NSMenuItem(
            title: "开机自动启动",
            action: #selector(toggleLaunchAtLogin),
            keyEquivalent: ""
        )
        launchAtLoginMenuItem.target = self
        menu.addItem(launchAtLoginMenuItem)

        preventSleepMenuItem = NSMenuItem(title: "阻止休眠", action: #selector(togglePreventSleep), keyEquivalent: "")
        preventSleepMenuItem.target = self
        menu.addItem(preventSleepMenuItem)

        menu.addItem(.separator())

        let quit = NSMenuItem(title: "退出 Marionette Keys", action: #selector(quitApp), keyEquivalent: "q")
        quit.target = self
        menu.addItem(quit)

        statusItem.menu = menu
    }

    private func startWatching() {
        permissionTimer?.invalidate()
        permissionTimer = nil
        let started = eventTap.start()
        log.notice("watching remote keys: \(started, privacy: .public)")
        refreshMenu()
    }

    private func beginPermissionPolling() {
        guard permissionTimer == nil else { return }
        permissionTimer = Timer.scheduledTimer(withTimeInterval: 1.5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                if AXIsProcessTrusted() {
                    self.startWatching()
                } else {
                    self.refreshMenu()
                }
            }
        }
    }

    private func promptForAccessibility() {
        let options = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(options)
    }

    private func refreshMenu() {
        let trusted = AXIsProcessTrusted()
        let active = trusted && eventTap.isRunning && !eventTap.isPaused

        if let button = statusItem.button {
            let symbolName: String
            if !trusted {
                symbolName = "keyboard.badge.exclamationmark"
            } else if eventTap.isPaused {
                symbolName = "keyboard"
            } else {
                symbolName = "keyboard.fill"
            }
            let image = NSImage(systemSymbolName: symbolName, accessibilityDescription: "Marionette Keys")
            image?.isTemplate = true
            button.image = image
            button.appearsDisabled = !active
        }

        if !trusted {
            statusRow.show("需要辅助功能权限", light: .systemRed)
        } else if !eventTap.isRunning {
            statusRow.show("未能启动按键监听", light: .systemRed)
        } else if eventTap.isPaused {
            statusRow.show("已暂停", light: .systemYellow)
        } else {
            statusRow.show("运行中", light: .systemGreen)
        }

        accessibilityMenuItem.isHidden = trusted
        pauseMenuItem.isHidden = !trusted
        pauseMenuItem.title = eventTap.isPaused ? "恢复监听" : "暂停监听"
        launchAtLoginMenuItem.state = SMAppService.mainApp.status == .enabled ? .on : .off
        switch sleepGuard.state {
        case .off:
            preventSleepMenuItem.title = "阻止休眠"
            preventSleepMenuItem.state = .off
        case .on:
            preventSleepMenuItem.title = "阻止休眠"
            preventSleepMenuItem.state = .on
        case .needsApproval:
            preventSleepMenuItem.title = "阻止休眠：请在“登录项”中允许 Marionette Keys"
            preventSleepMenuItem.state = .mixed
        case .failed:
            preventSleepMenuItem.title = "阻止休眠：未能生效"
            preventSleepMenuItem.state = .mixed
        }
    }

    @objc private func togglePreventSleep() {
        let on = !sleepGuard.isWanted
        UserDefaults.standard.set(on, forKey: Self.preventsSleepKey)
        sleepGuard.setWanted(on)
        refreshMenu()
    }

    @objc private func openAccessibilitySettings() {
        promptForAccessibility()
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
        beginPermissionPolling()
    }

    @objc private func togglePause() {
        eventTap.isPaused.toggle()
        refreshMenu()
    }

    @objc private func toggleLaunchAtLogin() {
        do {
            if SMAppService.mainApp.status == .enabled {
                try SMAppService.mainApp.unregister()
            } else {
                try SMAppService.mainApp.register()
            }
        } catch {
            NSLog("MarionetteKeys: Launch at Login failed: %@", error.localizedDescription)
        }
        refreshMenu()
    }

    @objc private func quitApp() {
        NSApplication.shared.terminate(nil)
    }
}

/// The menu's first line: a coloured light and what the helper is doing.
private final class StatusRowView: NSView {
    private let light = NSView()
    private let label = NSTextField(labelWithString: "")

    init() {
        super.init(frame: NSRect(x: 0, y: 0, width: 200, height: 24))
        light.wantsLayer = true
        light.layer?.cornerRadius = 4
        label.font = .menuFont(ofSize: 0)
        label.textColor = .labelColor
        for view in [light, label] {
            view.translatesAutoresizingMaskIntoConstraints = false
            addSubview(view)
        }
        NSLayoutConstraint.activate([
            light.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 14),
            light.centerYAnchor.constraint(equalTo: centerYAnchor),
            light.widthAnchor.constraint(equalToConstant: 8),
            light.heightAnchor.constraint(equalToConstant: 8),
            label.leadingAnchor.constraint(equalTo: light.trailingAnchor, constant: 7),
            label.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -14),
            label.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func show(_ text: String, light color: NSColor) {
        label.stringValue = text
        light.layer?.backgroundColor = color.cgColor
    }
}
