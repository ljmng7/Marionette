// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: Apache-2.0

import AppKit
import Carbon
import CoreGraphics
import Foundation
import IOKit
import IOKit.hidsystem

/// `NX_KEYTYPE_*` from IOKit's `ev_keymap.h`: what a Mac keyboard's special keys report.
enum AuxKey: Int32, Sendable {
    case soundUp = 0
    case soundDown = 1
    case brightnessUp = 2
    case brightnessDown = 3
    case mute = 7
    case play = 16
    case next = 17
    case previous = 18
}

/// What each top-row key does as a Mac media/system key (without fn, or with fn when "Use F1, F2,
/// etc. keys as standard function keys" is enabled).
enum TopRowAction: Sendable {
    case aux(AuxKey)
    case missionControl
    case spotlight
    case dictation
    case doNotDisturb

    /// Volume and brightness step again while held, as on a Mac keyboard.
    var repeats: Bool {
        if case .aux(let key) = self {
            return [.soundUp, .soundDown, .brightnessUp, .brightnessDown].contains(key)
        }
        return false
    }
}

/// What pressing the Globe / fn key alone does, matching `com.apple.HIToolbox` `AppleFnUsageType`.
enum GlobeKeyAction: Int, Sendable {
    case doNothing = 0
    case changeInputSource = 1
    case showEmojiAndSymbols = 2
    case startDictation = 3
}

/// Reads macOS keyboard preferences live so System Settings changes take effect immediately.
enum SystemPreferencesReader {
    /// "Use F1, F2, etc. keys as standard function keys" (`com.apple.keyboard.fnState`).
    static func useStandardFunctionKeys() -> Bool {
        CFPreferencesAppSynchronize(kCFPreferencesAnyApplication)
        guard let value = CFPreferencesCopyAppValue("com.apple.keyboard.fnState" as CFString, kCFPreferencesAnyApplication) else {
            return false
        }
        if let boolValue = value as? Bool { return boolValue }
        if let number = value as? NSNumber { return number.boolValue }
        return false
    }

    /// "Press 🌐 key to" (`com.apple.HIToolbox` -> `AppleFnUsageType`).
    static func globeKeyAction() -> GlobeKeyAction {
        let domain = "com.apple.HIToolbox" as CFString
        CFPreferencesAppSynchronize(domain)
        guard let value = CFPreferencesCopyAppValue("AppleFnUsageType" as CFString, domain) as? NSNumber,
              let action = GlobeKeyAction(rawValue: value.intValue) else {
            return .changeInputSource
        }
        return action
    }

    /// A configured macOS symbolic hotkey from `com.apple.symbolichotkeys`, if enabled and bound
    /// to a valid virtual key code.
    static func symbolicHotKey(id: Int) -> (keyCode: CGKeyCode, flags: CGEventFlags)? {
        let domain = "com.apple.symbolichotkeys" as CFString
        CFPreferencesAppSynchronize(domain)
        guard let root = CFPreferencesCopyAppValue("AppleSymbolicHotKeys" as CFString, domain) as? [String: Any],
              let entry = root[String(id)] as? [String: Any],
              let enabled = entry["enabled"] as? Bool, enabled,
              let value = entry["value"] as? [String: Any],
              let params = value["parameters"] as? [Int], params.count >= 3 else {
            return nil
        }
        let keyCode = params[1]
        // 65535 (0xFFFF) means no key code is bound.
        guard keyCode >= 0, keyCode < 0xFFFF else { return nil }
        let rawFlags = UInt64(bitPattern: Int64(params[2]))
        return (CGKeyCode(keyCode), CGEventFlags(rawValue: rawFlags))
    }
}

/// Switches macOS keyboard input sources via Carbon Text Input Sources (TIS).
@MainActor
final class InputSourceController {
    /// The last non-ASCII input source (for example Simplified Chinese Pinyin) used before
    /// switching to an ASCII layout with 中/英.
    private var lastNonASCIIID: String?
    /// The input source caps lock switched away from, to go back to when it turns off.
    private var beforeCapsLockID: String?

    /// Switches from a non-English input source such as pinyin to English, so caps lock types
    /// capitals.
    func enterCapsLock() {
        let current = TISCopyCurrentKeyboardInputSource().takeRetainedValue()
        guard !isASCIICapable(current),
              let ascii = TISCopyCurrentASCIICapableKeyboardInputSource()?.takeRetainedValue() else { return }
        beforeCapsLockID = sourceID(current)
        select(ascii)
    }

    /// Goes back to the input source ``enterCapsLock()`` left, if the person has not changed it since.
    func leaveCapsLock() {
        guard let id = beforeCapsLockID else { return }
        beforeCapsLockID = nil
        let current = TISCopyCurrentKeyboardInputSource().takeRetainedValue()
        guard isASCIICapable(current),
              let target = enabledKeyboardSources().first(where: { sourceID($0) == id }) else { return }
        select(target)
    }

    /// Matches macOS's 中/英 short-tap behaviour: switches between ABC (ASCII) and the most recent
    /// non-ASCII input source (such as Simplified Pinyin), or cycles enabled sources if all are
    /// ASCII.
    func toggleRomanOrCycle() {
        let sources = enabledKeyboardSources()
        guard sources.count > 1 else { return }

        let current = TISCopyCurrentKeyboardInputSource().takeRetainedValue()
        let currentID = sourceID(current)
        let currentIsASCII = isASCIICapable(current)

        if !currentIsASCII {
            lastNonASCIIID = currentID
            if let ascii = TISCopyCurrentASCIICapableKeyboardInputSource()?.takeRetainedValue() {
                select(ascii)
                return
            }
            if let firstASCII = sources.first(where: { isASCIICapable($0) }) {
                select(firstASCII)
                return
            }
        } else {
            if let remembered = lastNonASCIIID,
               let target = sources.first(where: { sourceID($0) == remembered }) {
                select(target)
                return
            }
            if let firstNonASCII = sources.first(where: { !isASCIICapable($0) }) {
                select(firstNonASCII)
                return
            }
        }
        cycleNext()
    }

    /// Cycles to the next enabled selectable keyboard input source (used by Globe / fn tap when
    /// configured to Change Input Source).
    func cycleNext() {
        let sources = enabledKeyboardSources()
        guard sources.count > 1 else { return }
        let current = TISCopyCurrentKeyboardInputSource().takeRetainedValue()
        let currentID = sourceID(current)
        if !isASCIICapable(current) { lastNonASCIIID = currentID }
        let index = sources.firstIndex { sourceID($0) == currentID } ?? -1
        let next = sources[(index + 1) % sources.count]
        select(next)
    }

    private func select(_ target: TISInputSource) {
        let targetID = sourceID(target)
        let status = TISSelectInputSource(target)
        // If TISSelectInputSource fails to switch into a CJK input mode on some macOS builds,
        // fall back to macOS's configured "Select the previous input source" hotkey (60).
        if status != noErr || sourceID(TISCopyCurrentKeyboardInputSource().takeRetainedValue()) != targetID {
            if let hotkey = SystemPreferencesReader.symbolicHotKey(id: 60) {
                MacSystemActions.stroke(hotkey.keyCode, flags: hotkey.flags)
            }
        }
    }

    private func enabledKeyboardSources() -> [TISInputSource] {
        let filter = [
            kTISPropertyInputSourceCategory as String: kTISCategoryKeyboardInputSource as Any,
            kTISPropertyInputSourceIsSelectCapable as String: true,
            kTISPropertyInputSourceIsEnabled as String: true,
        ] as CFDictionary
        return (TISCreateInputSourceList(filter, false)?.takeRetainedValue() as? [TISInputSource]) ?? []
    }

    private func sourceID(_ source: TISInputSource) -> String? {
        guard let pointer = TISGetInputSourceProperty(source, kTISPropertyInputSourceID) else { return nil }
        return Unmanaged<CFString>.fromOpaque(pointer).takeUnretainedValue() as String
    }

    private func isASCIICapable(_ source: TISInputSource) -> Bool {
        guard let pointer = TISGetInputSourceProperty(source, kTISPropertyInputSourceIsASCIICapable) else { return false }
        return CFBooleanGetValue(Unmanaged<CFBoolean>.fromOpaque(pointer).takeUnretainedValue())
    }
}

/// Executes native macOS actions for top-row keys and Globe / fn taps.
@MainActor
enum MacSystemActions {
    /// Apple Magic Keyboard virtual key codes for F5 (Dictation) and F6 (Do Not Disturb).
    private static let dictationKeyCode: CGKeyCode = 0xB0
    private static let doNotDisturbKeyCode: CGKeyCode = 0xB2

    /// Posts a special key as the Mac's keyboard driver reports it: a system-defined event, down
    /// then up.
    static func post(_ key: AuxKey) {
        for down in [true, false] {
            let flags = NSEvent.ModifierFlags(rawValue: down ? 0xA00 : 0xB00)
            let data1 = Int((key.rawValue << 16) | ((down ? 0xA : 0xB) << 8))
            let event = NSEvent.otherEvent(
                with: .systemDefined,
                location: .zero,
                modifierFlags: flags,
                timestamp: 0,
                windowNumber: 0,
                context: nil,
                subtype: 8,
                data1: data1,
                data2: -1
            )
            event?.cgEvent?.post(tap: .cghidEventTap)
        }
    }

    /// Posts a key stroke of this app's own, which the event tap ignores because the sender is not
    /// `ScreensharingAgent`.
    static func stroke(_ keyCode: CGKeyCode, flags: CGEventFlags = []) {
        for down in [true, false] {
            guard let event = CGEvent(keyboardEventSource: nil, virtualKey: keyCode, keyDown: down) else { continue }
            event.flags = flags
            event.post(tap: .cghidEventTap)
        }
    }

    static func perform(_ action: TopRowAction) {
        switch action {
        case .aux(let key):
            post(key)
        case .missionControl:
            NSWorkspace.shared.open(URL(fileURLWithPath: "/System/Applications/Mission Control.app"))
        case .spotlight:
            // Respect custom Spotlight shortcut (symbolic hotkey 64), defaulting to ⌘Space.
            if let hotkey = SystemPreferencesReader.symbolicHotKey(id: 64) {
                stroke(hotkey.keyCode, flags: hotkey.flags)
            } else {
                stroke(0x31, flags: .maskCommand)
            }
        case .dictation:
            startDictation()
        case .doNotDisturb:
            toggleDoNotDisturb()
        }
    }

    static func performGlobeAction(inputSources: InputSourceController) {
        switch SystemPreferencesReader.globeKeyAction() {
        case .doNothing:
            break
        case .changeInputSource:
            inputSources.cycleNext()
        case .showEmojiAndSymbols:
            // ⌃⌘Space opens the macOS Emoji & Symbols viewer in the active app.
            stroke(0x31, flags: [.maskControl, .maskCommand])
        case .startDictation:
            startDictation()
        }
    }

    static func startDictation() {
        // Use the user's configured Dictation shortcut (symbolic hotkey 164) if enabled; otherwise
        // post the Magic Keyboard F5 Dictation virtual key (0xB0).
        if let hotkey = SystemPreferencesReader.symbolicHotKey(id: 164) {
            stroke(hotkey.keyCode, flags: hotkey.flags)
        } else {
            stroke(dictationKeyCode)
        }
    }

    static func toggleDoNotDisturb() {
        // Use the user's configured Do Not Disturb shortcut (symbolic hotkey 175) if enabled;
        // otherwise post the Magic Keyboard F6 Do Not Disturb virtual key (0xB2).
        if let hotkey = SystemPreferencesReader.symbolicHotKey(id: 175) {
            stroke(hotkey.keyCode, flags: hotkey.flags)
        } else {
            stroke(doNotDisturbKeyCode)
        }
    }
}
