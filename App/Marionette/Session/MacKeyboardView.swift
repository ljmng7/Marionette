// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: GPL-3.0-or-later

import RemoteDesktopCore
import RemoteDesktopInteraction
import SwiftUI
import MarionetteKit

/// A Mac-layout keyboard for the input deck, drawn like the black Magic Keyboard sold in mainland
/// China (Simplified Chinese legends, no Touch ID key). Sends key codes, not text. The deck reads the
/// touches on it (``SessionModel/handleTouches(_:on:hitTested:)``): a key goes down when its finger
/// lifts or has held it, and is drawn pressed while a finger is on it. Modifiers latch as on the bar
/// above the system keyboard; both share the session model's modifier state. VoiceOver presses a key
/// with its own action.
struct MacKeyboardView: View {
    let session: SessionModel
    /// The deck's layout: the keys are drawn where it reads them.
    let layout: DeckLayout

    var body: some View {
        let pressed = session.uiState.deckPressedKeys
        ZStack(alignment: .topLeading) {
            ForEach(layout.keyFrames, id: \.key.id) { placed in
                // ← and → are drawn half height, level with ↓, as on a Magic Keyboard; the whole
                // column still reads as the key.
                let isSideArrow = placed.key.id == "leftArrow" || placed.key.id == "rightArrow"
                keyCap(placed.key, pressed: pressed.contains(placed.key.id))
                    .padding(.top, isSideArrow ? (placed.frame.height + DeckLayout.keySpacing) / 2 : 0)
                    .frame(width: placed.frame.width, height: placed.frame.height)
                    .offset(x: placed.frame.x - layout.keys.x, y: placed.frame.y - layout.keys.y)
            }
        }
        .frame(width: layout.keys.width, height: layout.keys.height, alignment: .topLeading)
        // The keyboard's body: the keys sit in a dark tray a little larger than they are. Upright,
        // they stand on the black around the picture instead.
        .background {
            if !session.uiState.isDeckUpright {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(LinearGradient(colors: [Color(white: 0.13), Color(white: 0.07)], startPoint: .top, endPoint: .bottom))
                    .overlay {
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .strokeBorder(LinearGradient(colors: [Color(white: 0.32), Color(white: 0.12)], startPoint: .top, endPoint: .bottom), lineWidth: 1)
                    }
                    .padding(-4)
                    .accessibilityHidden(true)
            }
        }
        .environment(\.colorScheme, .dark)
        // Key width is bounded by the screen, so legends stop growing at the largest
        // non-accessibility size.
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .disabled(!session.acceptsInput)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("mac-keyboard")
    }

    /// Upright, the keyboard's bottom corners sit in the screen's, so fn and → follow its curve,
    /// less the deck's margin.
    private func outerCorners(of key: MacKeyboardLayout.Key) -> (leading: Double, trailing: Double) {
        guard session.uiState.isDeckUpright else { return (MagicKeyCap<EmptyView>.radius, MagicKeyCap<EmptyView>.radius) }
        let screen = max(MagicKeyCap<EmptyView>.radius, Self.displayCornerRadius - 6)
        return (key.id == "function" ? screen : MagicKeyCap<EmptyView>.radius, key.id == "rightArrow" ? screen : MagicKeyCap<EmptyView>.radius)
    }

    /// The radius of the screen's corners. UIKit does not publish it; a screen without rounded
    /// corners has none.
    private static var displayCornerRadius: Double {
        let screen = UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.screen }.first
        return (screen?.value(forKey: "_displayCornerRadius") as? Double) ?? 0
    }

    @ViewBuilder
    private func keyCap(_ key: MacKeyboardLayout.Key, pressed: Bool) -> some View {
        let corners = outerCorners(of: key)
        if case .modifier(let modifier) = key.role {
            let state = session.uiState.modifiers.state(of: modifier, side: key.modifierSide)
            MagicKeyCap(
                isPressed: pressed,
                bottomLeadingRadius: corners.leading,
                bottomTrailingRadius: corners.trailing,
                isLatched: state != .off,
                isLocked: state == .locked,
                accessibilityName: key.accessibilityName,
                accessibilityValue: state == .off ? String(localized: "Off") : state == .oneShot ? String(localized: "On for the next key") : String(localized: "Locked"),
                onPress: { session.tapModifier(modifier, side: key.modifierSide) },
                onRelease: {}
            ) {
                MagicKeyLegend(key: key)
            }
            .accessibilityIdentifier(key.modifierSide == .left || modifier == .function ? "modifier-\(modifier.rawValue)" : "modifier-\(modifier.rawValue)-right")
        } else {
            MagicKeyCap(
                isPressed: pressed,
                bottomLeadingRadius: corners.leading,
                bottomTrailingRadius: corners.trailing,
                accessibilityName: key.accessibilityName,
                onPress: { session.pressMacKey(key.key) },
                onRelease: { session.releaseMacKey(key.key) }
            ) {
                MagicKeyLegend(key: key, isCapsLockOn: session.uiState.isMacKeyboardCapsLockOn)
            }
            .accessibilityIdentifier("mac-key-\(key.id)")
        }
    }
}

/// One key of the Magic Keyboard: a black cap with a soft top edge, raised off the tray by a thin
/// shadow, that sinks when pressed. The deck reads the touches, so the cap only draws them.
private struct MagicKeyCap<Label: View>: View {
    static var radius: Double { 5 }

    var isPressed: Bool
    var bottomLeadingRadius = Self.radius
    var bottomTrailingRadius = Self.radius
    /// A modifier that is down for the next key, or locked.
    var isLatched = false
    var isLocked = false
    let accessibilityName: String
    var accessibilityValue = ""
    var onPress: () -> Void
    var onRelease: () -> Void
    @ViewBuilder var label: Label

    var body: some View {
        label
            .padding(.horizontal, 5)
            .padding(.vertical, 4)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .foregroundStyle(Color(white: isLatched ? 1 : 0.94))
            // Like a MacBook's: a flat black cap, a hairline lighter at its top edge.
            .background(capColor, in: shape)
            .overlay {
                shape
                    .strokeBorder(isLatched ? Color(white: 0.85) : Color(white: 1, opacity: 0.07), lineWidth: isLatched ? 1 : 0.5)
            }
            .overlay(alignment: .topLeading) {
                if isLocked {
                    Image(systemName: "lock.fill")
                        .font(.system(size: 7, weight: .bold))
                        .foregroundStyle(Color(white: 0.9))
                        .padding(4)
                }
            }
            .contentShape(.rect)
            .accessibilityElement()
            .accessibilityLabel(accessibilityName)
            .accessibilityValue(accessibilityValue)
            .accessibilityAddTraits([.isButton, .isKeyboardKey])
            .accessibilityAction {
                onPress()
                onRelease()
            }
    }

    private var shape: UnevenRoundedRectangle {
        UnevenRoundedRectangle(
            topLeadingRadius: Self.radius,
            bottomLeadingRadius: bottomLeadingRadius,
            bottomTrailingRadius: bottomTrailingRadius,
            topTrailingRadius: Self.radius,
            style: .continuous
        )
    }

    private var capColor: Color {
        if isLatched { return Color(white: 0.30) }
        return Color(white: isPressed ? 0.26 : 0.13)
    }
}

/// What is printed on a key, as on the Simplified Chinese Magic Keyboard.
private struct MagicKeyLegend: View {
    let key: MacKeyboardLayout.Key
    /// Lights the 中/英 key's dot, as the Mac's green light.
    var isCapsLockOn = false

    var body: some View {
        switch Self.legend(for: key) {
        case .letter(let text):
            Text(text).font(.system(size: 16, weight: .regular))
                .overlay(alignment: .bottom) {
                    if text == "F" || text == "J" {
                        Capsule().fill(.secondary).frame(width: 7, height: 1.5).offset(y: 5)
                    }
                }
        case .stacked(let top, let bottom):
            VStack(spacing: 3) {
                Text(top).font(.system(size: 12))
                Text(bottom).font(.system(size: bottom.first?.isNumber == true ? 17 : 13))
            }
        case .quad(let topLeft, let topRight, let bottomLeft, let bottomRight):
            // Two even columns, the Chinese mark on the left and the ASCII one on the right; a row
            // with only one centres it.
            VStack(spacing: 4) {
                Self.pair(topLeft, topRight)
                Self.pair(bottomLeft, bottomRight)
            }
            .font(.system(size: 12.5))
        case .split(let left, let right, let bottom):
            // Two marks over the digit, in columns either side of it.
            VStack(spacing: 3) {
                Self.pair(left, right).font(.system(size: 12))
                Text(bottom).font(.system(size: 16))
            }
        case .corner(let text, let alignment, let symbol):
            Group {
                if symbol { Image(systemName: text).font(.system(size: 11)) } else { Text(text).font(.system(size: 10)) }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: alignment)
        case .capsLock:
            VStack(alignment: .leading) {
                Circle().fill(isCapsLockOn ? Color.green : Color(white: 0.35)).frame(width: 4, height: 4)
                Spacer(minLength: 0)
                Text("中/英").font(.system(size: 10))
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        case .function:
            ZStack {
                Text("fn").font(.system(size: 10))
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                Image(systemName: "globe").font(.system(size: 11))
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
            }
        case .modifier(let symbol, let word, let symbolAlignment):
            // Left of the space bar both sit on the left, right of it both on the right.
            ZStack {
                Text(symbol).font(.system(size: 11))
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: symbolAlignment)
                Text(word).font(.system(size: 10))
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: symbolAlignment == .topLeading ? .bottomLeading : .bottomTrailing)
            }
        case .functionKey(let symbol, let name):
            // As on the Magic Keyboard: the symbol a little above the middle, the name well below it.
            VStack(spacing: 0) {
                Spacer(minLength: 0)
                Image(systemName: symbol).font(.system(size: 13)).frame(height: 15)
                Spacer(minLength: 4).frame(maxHeight: 9)
                Text(name).font(.system(size: 8.5))
                Spacer(minLength: 0)
            }
            .offset(y: 1)
        case .arrow(let symbol):
            Image(systemName: symbol).font(.system(size: 7))
        case .blank:
            Color.clear
        }
    }

    @ViewBuilder
    private static func pair(_ left: String, _ right: String) -> some View {
        if left.isEmpty, right.isEmpty {
            Text(" ")
        } else {
            HStack(spacing: 2) {
                Text(left).frame(maxWidth: .infinity)
                Text(right).frame(maxWidth: .infinity)
            }
            .lineLimit(1)
            .minimumScaleFactor(0.5)
        }
    }

    enum Legend {
        case letter(String)
        case stacked(String, String)
        case quad(String, String, String, String)
        case split(String, String, String)
        /// One legend in a corner: a word, or an SF Symbol when `symbol` is true.
        case corner(String, Alignment, symbol: Bool)
        case capsLock
        case function
        case modifier(symbol: String, word: String, symbolAlignment: Alignment)
        case functionKey(symbol: String, name: String)
        case arrow(String)
        case blank
    }

    /// The Mac's own F-row symbols, F1 to F12.
    private static let functionSymbols = [
        "sun.min", "sun.max", "rectangle.3.group", "magnifyingglass", "mic", "moon",
        "backward", "playpause", "forward", "speaker.slash", "speaker.wave.1", "speaker.wave.3",
    ]

    private static let punctuation: [String: Legend] = [
        "graveAccent": .stacked("~", "·"),
        "digit1": .stacked("!", "1"), "digit2": .stacked("@", "2"), "digit3": .stacked("#", "3"),
        "digit4": .split("¥", "$", "4"), "digit5": .stacked("%", "5"), "digit6": .split("…", "^", "6"),
        "digit7": .stacked("&", "7"), "digit8": .stacked("*", "8"), "digit9": .stacked("(", "9"),
        "digit0": .stacked(")", "0"),
        "hyphen": .stacked("—", "-"), "equal": .stacked("+", "="),
        "openBracket": .quad("「", "{", "【", "["),
        "closeBracket": .quad("」", "}", "】", "]"),
        "backslash": .quad("", "|", "、", "\\"),
        "semicolon": .stacked(":", ";"),
        "quote": .stacked("″", "′"),
        "comma": .quad("《", "<", ",", ""),
        "period": .quad("》", ">", "｡", "."),
        "slash": .stacked("?", "/"),
    ]

    static func legend(for key: MacKeyboardLayout.Key) -> Legend {
        if let legend = punctuation[key.id] { return legend }
        switch key.role {
        case .function:
            let index = Int(key.key.rawValue - KeyCode.f1.rawValue)
            return .functionKey(symbol: functionSymbols.indices.contains(index) ? functionSymbols[index] : "circle", name: key.label)
        case .modifier(let modifier):
            switch modifier {
            case .function: return .function
            case .control, .option, .command:
                let symbol = modifier == .control ? "⌃" : modifier == .option ? "⌥" : "⌘"
                let word = modifier == .control ? "control" : modifier == .option ? "option" : "command"
                return .modifier(symbol: symbol, word: word, symbolAlignment: key.modifierSide == .left ? .topLeading : .topTrailing)
            case .shift: return .corner("shift", key.modifierSide == .left ? .bottomLeading : .bottomTrailing, symbol: true)
            }
        case .character:
            return .letter(key.label.uppercased())
        case .editing:
            switch key.id {
            case "escape": return .corner("esc", .bottomLeading, symbol: false)
            case "tab": return .corner("arrow.right.to.line", .bottomLeading, symbol: true)
            case "capsLock": return .capsLock
            case "deleteBackward": return .corner("delete.left", .bottomTrailing, symbol: true)
            case "returnOrEnter": return .corner("return", .bottomTrailing, symbol: true)
            case "leftArrow": return .arrow("arrowtriangle.left.fill")
            case "rightArrow": return .arrow("arrowtriangle.right.fill")
            case "upArrow": return .arrow("arrowtriangle.up.fill")
            case "downArrow": return .arrow("arrowtriangle.down.fill")
            default: return .blank
            }
        }
    }
}
