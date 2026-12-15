// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: Apache-2.0

import CoreGraphics
import Darwin
import Foundation
import os

/// What the helper sees and does, for `log stream --predicate 'subsystem == "com.jazminli.MarionetteKeys"'`.
let log = Logger(subsystem: "com.jazminli.MarionetteKeys", category: "keys")

/// Watches the session's keyboard events and intercepts only those posted by `ScreensharingAgent`,
/// translating remote F1–F12, fn / Globe and Caps Lock (中/英) into native Mac keyboard behaviour.
/// Events from built-in and physical keyboards are never modified.
@MainActor
final class RemoteKeyEventTap {
    /// The process that injects a Screen Sharing viewer's key events.
    private static let agentName = "ScreensharingAgent"

    /// macOS virtual key codes for the two special keys this tap tracks.
    private static let capsLockKeyCode: Int64 = 0x39
    private static let fnKeyCode: Int64 = 0x3F

    /// How long 中/英 must be held to toggle true Caps Lock rather than switching input source.
    private static let capsHoldDelay: TimeInterval = 0.45
    /// Maximum hold duration for a lone fn tap to trigger the Globe key action.
    private static let globeTapMaxDuration: TimeInterval = 0.6

    private static let topRow: [Int64: TopRowAction] = [
        0x7A: .aux(.brightnessDown),   // F1
        0x78: .aux(.brightnessUp),     // F2
        0x63: .missionControl,         // F3
        0x76: .spotlight,              // F4
        0x60: .dictation,              // F5
        0x61: .doNotDisturb,           // F6
        0x62: .aux(.previous),         // F7
        0x64: .aux(.play),             // F8
        0x65: .aux(.next),             // F9
        0x6D: .aux(.mute),             // F10
        0x67: .aux(.soundDown),        // F11
        0x6F: .aux(.soundUp),          // F12
    ]

    private let inputSources = InputSourceController()
    private var tap: CFMachPort?
    private var runLoopSource: CFRunLoopSource?
    private var processNames: [pid_t: String] = [:]

    /// Whether the viewer is currently holding fn (from its own key events, not the fn flag macOS
    /// attaches to every F key).
    private var fnHeld = false
    private var fnUsedWithOtherKey = false
    private var fnDownAt: TimeInterval = 0

    /// State of the viewer's Caps Lock (中/英) key for short-tap vs long-press detection.
    private var capsDown = false
    private var capsToggledDuringHold = false
    /// Whether the viewer has locked caps. Kept here: the caps state this helper can set is one
    /// macOS clears when the input source changes.
    private var capsLocked = false
    private var capsHoldTimer: Timer?

    /// When paused, every event passes through untouched.
    var isPaused = false {
        didSet {
            if isPaused { resetTrackedKeys() }
        }
    }

    var isRunning: Bool { tap != nil }

    /// Installs and enables the session event tap. Returns `true` if active.
    @discardableResult
    func start() -> Bool {
        if tap != nil { return true }
        let mask = (1 << CGEventType.keyDown.rawValue)
            | (1 << CGEventType.keyUp.rawValue)
            | (1 << CGEventType.flagsChanged.rawValue)
        let userInfo = Unmanaged.passUnretained(self).toOpaque()
        guard let created = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: CGEventMask(mask),
            callback: Self.tapCallback,
            userInfo: userInfo
        ) else {
            return false
        }
        let source = CFMachPortCreateRunLoopSource(nil, created, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: created, enable: true)
        tap = created
        runLoopSource = source
        return true
    }

    func stop() {
        resetTrackedKeys()
        if let source = runLoopSource {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes)
            runLoopSource = nil
        }
        if let existing = tap {
            CGEvent.tapEnable(tap: existing, enable: false)
            CFMachPortInvalidate(existing)
            tap = nil
        }
    }

    private func resetTrackedKeys() {
        fnHeld = false
        fnUsedWithOtherKey = false
        capsDown = false
        capsToggledDuringHold = false
        capsHoldTimer?.invalidate()
        capsHoldTimer = nil
    }

    /// Runs on the main run loop where the tap's source is scheduled.
    private static let tapCallback: CGEventTapCallBack = { _, type, event, userInfo in
        guard let userInfo else { return Unmanaged.passUnretained(event) }
        let controller = Unmanaged<RemoteKeyEventTap>.fromOpaque(userInfo).takeUnretainedValue()
        nonisolated(unsafe) let boxedEvent = event
        let passThrough = MainActor.assumeIsolated {
            controller.handle(type: type, event: boxedEvent)
        }
        return passThrough ? Unmanaged.passUnretained(event) : nil
    }

    /// Returns `true` to pass the event through untouched (or with updated flags), `false` to
    /// swallow it.
    private func handle(type: CGEventType, event: CGEvent) -> Bool {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
            return true
        }
        let pid = pid_t(event.getIntegerValueField(.eventSourceUnixProcessID))
        // Hardware keyboards report PID 0; only ScreensharingAgent events belong to remote viewers.
        guard pid != 0, processName(for: pid) == Self.agentName else {
            return true
        }
        // Paused or not: left as it is, it would be typed as boxes.
        if type == .keyDown || type == .keyUp, restoreLiteralText(in: event) { return true }
        guard !isPaused else { return true }

        let keyCode = event.getIntegerValueField(.keyboardEventKeycode)
        log.debug("remote type \(type.rawValue, privacy: .public) key 0x\(String(keyCode, radix: 16), privacy: .public) flags 0x\(String(event.flags.rawValue, radix: 16), privacy: .public)")

        // Track fn / Globe (0x3F).
        if keyCode == Self.fnKeyCode {
            handleFnEvent(type: type, event: event)
            return true
        }

        // Any other key press while fn is held means fn is being used as a modifier, not a lone tap.
        if fnHeld, type == .keyDown || (type == .flagsChanged && keyCode != Self.fnKeyCode) {
            fnUsedWithOtherKey = true
        }

        // Handle Caps Lock / 中/英 (0x39).
        if keyCode == Self.capsLockKeyCode {
            handleCapsLockEvent(type: type, event: event)
            return false
        }

        // Handle top-row F1–F12 keys (unless Command or Control is held for a shortcut).
        if type != .flagsChanged,
           let action = Self.topRow[keyCode],
           event.flags.intersection([.maskCommand, .maskControl]).isEmpty {
            let standardFKeys = SystemPreferencesReader.useStandardFunctionKeys()
            let shouldRunSpecialAction = (fnHeld == standardFKeys)
            if shouldRunSpecialAction {
                if type == .keyDown,
                   event.getIntegerValueField(.keyboardEventAutorepeat) == 0 || action.repeats {
                    MacSystemActions.perform(action)
                }
                return false
            }
        }

        // ScreensharingAgent builds modifier flags from its own state, without caps lock: add the
        // viewer's.
        if (type == .keyDown || type == .keyUp), capsLocked {
            event.flags.insert(.maskAlphaShift)
        }

        return true
    }

    /// Letters the viewer chose in an input method of its own come as private-use characters
    /// (`LiteralText` in ARDProtocol, which has the same numbers), because the agent would press the
    /// keys of plain ones and this Mac's input method would compose them again. A character that an
    /// event carries itself goes past the input method.
    private func restoreLiteralText(in event: CGEvent) -> Bool {
        // The agent gives a character that no key types key code 0.
        guard event.getIntegerValueField(.keyboardEventKeycode) == 0 else { return false }
        var length = 0
        var unit: UniChar = 0
        event.keyboardGetUnicodeString(maxStringLength: 1, actualStringLength: &length, unicodeString: &unit)
        guard length == 1, (0xE020...0xE07E).contains(unit) else { return false }
        unit -= 0xE000
        event.keyboardSetUnicodeString(stringLength: 1, unicodeString: &unit)
        return true
    }

    private func handleFnEvent(type: CGEventType, event: CGEvent) {
        let isDown: Bool
        switch type {
        case .flagsChanged:
            // The agent builds flags from its own state, so they cannot be trusted to say whether
            // fn went down or up: its events come in pairs, down then up.
            isDown = !fnHeld
        case .keyDown:
            isDown = true
        case .keyUp:
            isDown = false
        default:
            return
        }

        let now = ProcessInfo.processInfo.systemUptime
        if isDown {
            if !fnHeld {
                fnHeld = true
                fnUsedWithOtherKey = false
                fnDownAt = now
            }
        } else if fnHeld {
            fnHeld = false
            let heldDuration = now - fnDownAt
            if !fnUsedWithOtherKey, heldDuration < Self.globeTapMaxDuration {
                MacSystemActions.performGlobeAction(inputSources: inputSources)
            }
        }
    }

    private func handleCapsLockEvent(type: CGEventType, event: CGEvent) {
        let isDown: Bool
        switch type {
        case .flagsChanged:
            // As for fn: the agent leaves Caps Lock out of its flags, so its events alternate.
            isDown = !capsDown
        case .keyDown:
            isDown = true
        case .keyUp:
            isDown = false
        default:
            return
        }

        if isDown {
            guard !capsDown else { return }
            capsDown = true
            capsToggledDuringHold = false
            capsHoldTimer?.invalidate()
            capsHoldTimer = Timer.scheduledTimer(withTimeInterval: Self.capsHoldDelay, repeats: false) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self, self.capsDown else { return }
                    self.capsToggledDuringHold = true
                    self.setCapsLocked(!self.capsLocked)
                }
            }
        } else {
            capsHoldTimer?.invalidate()
            capsHoldTimer = nil
            guard capsDown else { return }
            capsDown = false
            guard !capsToggledDuringHold else { return }
            // On a real Chinese Mac keyboard, a short tap while Caps Lock is on turns Caps Lock
            // off; while it is off, a short tap switches between English (ABC) and Chinese.
            if capsLocked {
                setCapsLocked(false)
            } else {
                inputSources.toggleRomanOrCycle()
            }
        }
    }

    /// Input methods do not see this caps lock, so Chinese input would still compose pinyin. With
    /// caps on the helper switches to English, as a real keyboard's caps lock does under Chinese
    /// input, and back to the input source it left when caps goes off.
    private func setCapsLocked(_ on: Bool) {
        capsLocked = on
        if on {
            inputSources.enterCapsLock()
        } else {
            inputSources.leaveCapsLock()
        }
    }

    /// The executable basename for `pid`, cached while the process lives (`proc_name` truncates to
    /// 16 characters, too short for `ScreensharingAgent`).
    private func processName(for pid: pid_t) -> String {
        if let cached = processNames[pid] { return cached }
        var buffer = [UInt8](repeating: 0, count: 4 * Int(MAXPATHLEN))
        let length = proc_pidpath(pid, &buffer, UInt32(buffer.count))
        let name: String
        if length > 0 {
            let path = String(decoding: buffer.prefix(Int(length)), as: UTF8.self)
            name = (path as NSString).lastPathComponent
            processNames[pid] = name
        } else {
            name = "pid \(pid)"
        }
        return name
    }
}
