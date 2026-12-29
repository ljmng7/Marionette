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
    /// The screen less the deck's margin, in the layout's coordinates, when the keys stand at its bottom
    /// edge: the keys in its corners follow their curve.
    var screen: CGRect?

    /// An iPhone's keyboard held upright (``MacKeyboardLayout/narrow``).
    private var isNarrowKeyboard: Bool { layout.keyFrames.contains { $0.key.role == .layerSwitch } }

    var body: some View {
        let pressed = session.uiState.deckPressedKeys
        // On a screen with square corners, the keyboard has the trackpad's.
        let corner = ScreenCorner(screen: screen, radius: screen == nil ? 0 : max(TrackpadOutline.radius, Self.displayCornerRadius - DeckLayout.margin))
        ZStack(alignment: .topLeading) {
            ForEach(layout.keyFrames, id: \.key.id) { placed in
                // ← and → are drawn half height, level with ↓, as on a Magic Keyboard; the whole
                // column still reads as the key. In a corner as round as an iPhone's, half a key is
                // too little to see, and both are whole.
                let isSideArrow = placed.key.id == "leftArrow" || placed.key.id == "rightArrow"
                let inset = isSideArrow && corner.radius < 30 ? (placed.frame.height + DeckLayout.keySpacing) / 2 : 0
                let frame = CGRect(x: placed.frame.x, y: placed.frame.y + inset, width: placed.frame.width, height: placed.frame.height - inset)
                keyCap(placed.key, pressed: pressed.contains(placed.key.id), shape: corner.shape(ofKeyAt: frame), size: frame.size)
                    .padding(.top, inset)
                    .frame(width: placed.frame.width, height: placed.frame.height)
                    .offset(x: placed.frame.x - layout.keys.x, y: placed.frame.y - layout.keys.y)
            }
        }
        .frame(width: layout.keys.width, height: layout.keys.height, alignment: .topLeading)
        .environment(\.colorScheme, .dark)
        // Key width is bounded by the screen, so legends stop growing at the largest
        // non-accessibility size.
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .disabled(!session.acceptsInput)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("mac-keyboard")
    }

    /// The radius of the keys' corners, and of the trackpad's beside them.
    nonisolated static let cornerRadius = 5.0

    /// The radius of the screen's corners. UIKit does not publish it; a screen without rounded
    /// corners has none.
    static var displayCornerRadius: Double {
        let screen = UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.screen }.first
        return (screen?.value(forKey: "_displayCornerRadius") as? Double) ?? 0
    }

    @ViewBuilder
    private func keyCap(_ key: MacKeyboardLayout.Key, pressed: Bool, shape: KeyShape, size: CGSize) -> some View {
        if case .modifier(let modifier) = key.role {
            let state = session.uiState.modifiers.state(of: modifier, side: key.modifierSide)
            MagicKeyCap(
                isPressed: pressed,
                shape: shape,
                isSmall: MagicKeyLegend.isSmall(size),
                isLatched: state != .off,
                isLocked: state == .locked,
                accessibilityName: key.accessibilityName,
                accessibilityValue: state == .off ? String(localized: "Off") : state == .oneShot ? String(localized: "On for the next key") : String(localized: "Locked"),
                onPress: { session.tapModifier(modifier, side: key.modifierSide) },
                onRelease: {}
            ) {
                MagicKeyLegend(key: key, size: size, isCentered: isNarrowKeyboard, isCut: shape.isCut)
            }
            .accessibilityIdentifier(key.modifierSide == .left || modifier == .function ? "modifier-\(modifier.rawValue)" : "modifier-\(modifier.rawValue)-right")
        } else if key.role == .layerSwitch {
            let isOn = session.uiState.isDeckFunctionLayerOn
            MagicKeyCap(
                isPressed: pressed,
                shape: shape,
                isSmall: MagicKeyLegend.isSmall(size),
                isLatched: isOn,
                isLocked: isOn,
                accessibilityName: key.accessibilityName,
                accessibilityValue: isOn ? String(localized: "Locked") : String(localized: "Off"),
                onPress: { session.pressDeckKey(key) },
                onRelease: { session.releaseDeckKey(key) }
            ) {
                MagicKeyLegend(key: key, size: size, isCentered: isNarrowKeyboard)
            }
            .accessibilityAction(named: "Function Keys") { session.toggleDeckFunctionLayer() }
            .accessibilityIdentifier("modifier-function")
        } else {
            MagicKeyCap(
                isPressed: pressed,
                shape: shape,
                isSmall: MagicKeyLegend.isSmall(size),
                accessibilityName: key.accessibilityName,
                onPress: { session.pressDeckKey(key) },
                onRelease: { session.releaseDeckKey(key) }
            ) {
                MagicKeyLegend(key: key, size: size, isCentered: isNarrowKeyboard, isCut: shape.isCut, isCapsLockOn: session.uiState.isMacKeyboardCapsLockOn)
            }
            .accessibilityIdentifier("mac-key-\(key.id)")
        }
    }
}

/// The rounded rectangle the bottom corners of the keyboard have to stay within.
private struct ScreenCorner {
    var screen: CGRect?
    var radius: Double

    func shape(ofKeyAt frame: CGRect) -> KeyShape {
        guard let screen, radius > KeyShape.radius else { return KeyShape() }
        var shape = KeyShape()
        shape.screen = screen.offsetBy(dx: -frame.minX, dy: -frame.minY)
        shape.screenRadius = radius
        // Only the key whose own corner lies outside the curve loses anything that shows.
        let center = CGPoint(x: min(max(frame.midX, screen.minX + radius), screen.maxX - radius), y: screen.maxY - radius)
        shape.isCut = radius > 30 && [frame.minX, frame.maxX].contains { x in
            let beyond = x < screen.minX + radius || x > screen.maxX - radius
            return beyond && frame.maxY > center.y && hypot(x - center.x, frame.maxY - center.y) > radius + 6
        }
        return shape
    }
}

/// A key cap: a rounded rectangle, less what the screen's corner takes of it.
private struct KeyShape: Shape {
    static let radius = MacKeyboardView.cornerRadius
    var screen: CGRect?
    var screenRadius = 0.0
    var isCut = false

    nonisolated func path(in rect: CGRect) -> Path {
        let cap = Path(roundedRect: rect, cornerRadius: Self.radius, style: .continuous)
        guard let screen else { return cap }
        // The top corners of the screen are far above: only the bottom ones matter here.
        let inside = Path(roundedRect: screen.offsetBy(dx: rect.minX, dy: rect.minY), cornerRadius: screenRadius, style: .circular)
        return cap.intersection(inside)
    }
}

/// One key of the Magic Keyboard: a black cap with a soft top edge, raised off the tray by a thin
/// shadow, that sinks when pressed. The deck reads the touches, so the cap only draws them.
private struct MagicKeyCap<Label: View>: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var isPressed: Bool
    var shape: KeyShape
    /// Too small a key for the usual room around its legend.
    var isSmall = false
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
            .padding(.horizontal, isSmall ? 2 : 5)
            .padding(.vertical, isSmall ? 2 : 4)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .foregroundStyle(Color(white: isLatched ? 1 : 0.94))
            // Like a MacBook's: a flat black cap, a hairline lighter at its top edge.
            .background(capColor, in: shape)
            .overlay {
                shape
                    .stroke(isLatched ? Color(white: 0.85) : Color(white: 1, opacity: 0.07), lineWidth: isLatched ? 1 : 0.5)
            }
            .overlay(alignment: .topLeading) {
                if isLocked {
                    Image(systemName: "lock.fill")
                        .font(.system(size: 7, weight: .bold))
                        .foregroundStyle(Color(white: 0.9))
                        .padding(4)
                }
            }
            .scaleEffect(isPressed && !reduceMotion ? 0.97 : 1)
            .animation(reduceMotion || isPressed ? nil : .easeOut(duration: 0.09), value: isPressed)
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

    private var capColor: Color {
        if isLatched { return Color(white: isPressed ? 0.38 : 0.30) }
        return Color(white: isPressed ? 0.26 : 0.13)
    }
}

/// What is printed on a key, as on the Simplified Chinese Magic Keyboard. Legends shrink with the key,
/// and on an iPhone's narrowest keys leave out what would not be legible: the second mark of a pair and
/// the modifiers' names.
private struct MagicKeyLegend: View {
    let key: MacKeyboardLayout.Key
    let size: CGSize
    /// On the narrow keyboard, words and symbols are in the middle of their keys, not in a corner.
    var isCentered = false
    /// In a screen corner that takes the key's own outer corner.
    var isCut = false
    /// Lights the 中/英 key's dot, as the Mac's green light.
    var isCapsLockOn = false

    static func isSmall(_ size: CGSize) -> Bool { size.width < 40 || size.height < 44 }

    private var isNarrow: Bool { size.width < 34 }
    /// How far legends stacked in two lines shrink to fit the key's height.
    private var scale: Double { min(1, max(0.6, size.height / 50)) }

    var body: some View {
        legend
            .lineLimit(1)
            .minimumScaleFactor(0.5)
    }

    @ViewBuilder
    private var legend: some View {
        switch Self.legend(for: key) {
        case .letter(let text):
            Text(text).font(.system(size: 16, weight: .regular))
                .overlay(alignment: .bottom) {
                    if text == "F" || text == "J" {
                        Capsule().fill(.secondary).frame(width: 7, height: 1.5).offset(y: size.height < 44 ? 2 : 5)
                    }
                }
        case .stacked(let top, let bottom):
            stack(top, bottom)
        case .quad(let topLeft, let topRight, let bottomLeft, let bottomRight):
            if isNarrow {
                stack(topRight.isEmpty ? topLeft : topRight, bottomRight.isEmpty ? bottomLeft : bottomRight)
            } else {
                // Two even columns, the Chinese mark on the left and the ASCII one on the right; a row
                // with only one centres it.
                VStack(spacing: 4 * scale) {
                    Self.pair(topLeft, topRight)
                    Self.pair(bottomLeft, bottomRight)
                }
                .font(.system(size: 12.5 * scale))
            }
        case .split(let left, let right, let bottom):
            if isNarrow {
                stack(right, bottom)
            } else {
                // Two marks over the digit, in columns either side of it.
                VStack(spacing: 3 * scale) {
                    Self.pair(left, right).font(.system(size: 12 * scale))
                    Text(bottom).font(.system(size: 16 * scale))
                }
            }
        case .corner(let text, let alignment, let symbol):
            let size = isCentered ? 13.0 : symbol ? 11 : 10
            Group {
                if symbol { Image(systemName: text).font(.system(size: size)) } else { Text(text).font(.system(size: size)) }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: isCentered ? .center : alignment)
        case .capsLock:
            let light = Circle().fill(isCapsLockOn ? Color.green : Color(white: 0.35)).frame(width: 4, height: 4)
            if isCentered {
                Text("中/英").font(.system(size: 13))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .overlay(alignment: .topLeading) { light }
            } else {
                VStack(alignment: .leading) {
                    light
                    Spacer(minLength: 0)
                    Text("中/英").font(.system(size: 10))
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            }
        case .function:
            if isCentered {
                Text("fn").font(.system(size: 13))
            } else if isNarrow {
                Text("fn").font(.system(size: 10))
            } else {
                // Opposite corners: the one between them can be the screen's, which takes the key's.
                ZStack {
                    // In the place of the other modifiers' symbols, and as big as they look.
                    Text("⌘").font(.system(size: 11)).hidden()
                        .overlay { Image(systemName: "globe").font(.system(size: 8.5)) }
                        .padding(.leading, isCut ? 4 : 0)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    Text("fn").font(.system(size: 10))
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                }
            }
        case .modifier(let symbol, let word, let symbolAlignment):
            // The longest name would be smaller than the others on a key as narrow as this.
            if size.width < 40 {
                Text(symbol).font(.system(size: 13))
            } else {
                // Left of the space bar both sit on the left, right of it both on the right.
                ZStack {
                    Text(symbol).font(.system(size: 11))
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: symbolAlignment)
                    Text(word).font(.system(size: 10))
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: symbolAlignment == .topLeading ? .bottomLeading : .bottomTrailing)
                }
            }
        case .functionKey(let symbol, let name):
            // As on the Magic Keyboard: the symbol a little above the middle, the name well below it.
            VStack(spacing: 0) {
                Spacer(minLength: 0)
                Image(systemName: symbol).font(.system(size: 13 * scale)).frame(height: 15 * scale)
                Spacer(minLength: 1).frame(maxHeight: 9)
                Text(name).font(.system(size: isNarrow ? 7.5 : 8.5))
                Spacer(minLength: 0)
            }
            .offset(y: size.height < 44 ? 0 : 1)
        case .arrow(let symbol):
            Image(systemName: symbol).font(.system(size: 7))
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
        case .blank:
            Color.clear
        }
    }

    private func stack(_ top: String, _ bottom: String) -> some View {
        VStack(spacing: 3 * scale) {
            Text(top).font(.system(size: 12 * scale))
            Text(bottom).font(.system(size: (bottom.first?.isNumber == true ? 17 : 13) * scale))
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
        case .layerSwitch:
            return .function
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
