// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: GPL-3.0-or-later

import RemoteDesktopCore
import RemoteDesktopInteraction
import SwiftUI
import UIKit
import MarionetteKit

/// The bar above the system keyboard: one row of the keys a Mac needs that the
/// system keyboard lacks, all the same width.
///
/// ⌃, ⌥ and ⌘ stay down from a tap until the next key or click; a second tap lets them go. Escape,
/// tab and the arrows are held for as long as they are pressed, so the Mac repeats them. The key caps
/// are opaque, on no background of their own.
struct KeyboardAccessoryBar: View {
    let session: SessionModel

    private static let editingKeys: [(key: KeyCode, title: String, name: String, image: String?)] = [
        (.escape, String(localized: "esc"), String(localized: "Escape"), nil),
        (.tab, String(localized: "tab"), String(localized: "Tab"), "arrow.right.to.line"),
        (.graveAccent, "`", String(localized: "Grave Accent"), nil),
    ]

    private static let modifiers: [ModifierLatch.Modifier] = [.control, .option, .command]

    private static let arrowKeys: [(key: KeyCode, name: String, image: String)] = [
        (.leftArrow, String(localized: "Left Arrow"), "arrow.left"),
        (.upArrow, String(localized: "Up Arrow"), "arrow.up"),
        (.downArrow, String(localized: "Down Arrow"), "arrow.down"),
        (.rightArrow, String(localized: "Right Arrow"), "arrow.right"),
    ]

    var body: some View {
        HStack(spacing: 5) {
            ForEach(Self.editingKeys, id: \.name) { entry in
                SessionKeyCap(session: session, key: entry.key, title: entry.title, name: entry.name, systemImage: entry.image)
            }
            ForEach(Self.modifiers, id: \.self) { modifier in
                StickyModifierKeyCap(session: session, modifier: modifier)
            }
            ForEach(Self.arrowKeys, id: \.name) { entry in
                SessionKeyCap(session: session, key: entry.key, title: "", name: entry.name, systemImage: entry.image)
            }
            // Upright, the keyboard stays up: there is nothing to hide it with.
            if !session.uiState.isDeckUpright {
                KeyCap(accessibilityName: String(localized: "Hide Keyboard"), onPress: {}, onRelease: { session.setInputPanel(.hidden) }) {
                    Image(systemName: "keyboard.chevron.compact.down")
                        .font(.system(.callout, design: .rounded).weight(.semibold))
                }
                .accessibilityIdentifier("accessory-dismiss")
            }
        }
        .padding(KeyboardAccessoryView.margin)
        .frame(height: KeyboardAccessoryView.height)
        // Fixed height, like the keyboard under it: keys stop growing at the largest
        // non-accessibility size.
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .disabled(!session.acceptsInput)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("keyboard-accessory")
    }
}

/// ⌃, ⌥ or ⌘ on the bar above the system keyboard: down from a tap until the next key or click, or
/// until it is tapped again.
private struct StickyModifierKeyCap: View {
    let session: SessionModel
    let modifier: ModifierLatch.Modifier

    var body: some View {
        let isDown = session.uiState.modifiers.state(of: modifier) != .off
        KeyCap(
            tone: isDown ? .active : .control,
            accessibilityName: ModifierKeyCap.name(of: modifier),
            accessibilityValue: isDown ? String(localized: "On for the next key") : String(localized: "Off"),
            onPress: {
                session.onFeedback?(.keyPress(.control))
                session.toggleModifier(modifier)
            },
            onRelease: {}
        ) {
            Text(modifier.symbol)
                .font(.system(.body, design: .rounded).weight(.semibold))
        }
        .accessibilityIdentifier("modifier-\(modifier.rawValue)")
    }
}

/// Letters on their way to being words.
private final class CompositionLabel: UILabel {
    private static let insets = UIEdgeInsets(top: 6, left: 12, bottom: 6, right: 12)

    init() {
        super.init(frame: .zero)
        font = .preferredFont(forTextStyle: .title3)
        textColor = .white
        // The end is what is being typed.
        lineBreakMode = .byTruncatingHead
        textAlignment = .center
        layer.backgroundColor = UIColor(white: 0.25, alpha: 1).cgColor
        layer.cornerRadius = MacKeyboardView.cornerRadius
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not used")
    }

    override func sizeThatFits(_ size: CGSize) -> CGSize {
        let text = super.sizeThatFits(size)
        return CGSize(width: text.width + Self.insets.left + Self.insets.right, height: text.height + Self.insets.top + Self.insets.bottom)
    }

    override func drawText(in rect: CGRect) {
        super.drawText(in: rect.inset(by: Self.insets))
    }
}

/// Hosts the bar as a UIKit input accessory view.
final class KeyboardAccessoryView: UIView {
    private let host: UIHostingController<KeyboardAccessoryBar>
    private let compositionLabel = CompositionLabel()

    /// What an input method is composing, shown just above the bar until its words are chosen.
    var composition = "" {
        didSet {
            compositionLabel.text = composition
            compositionLabel.isHidden = composition.isEmpty
            setNeedsLayout()
        }
    }

    init(session: SessionModel) {
        host = UIHostingController(rootView: KeyboardAccessoryBar(session: session))
        super.init(frame: CGRect(x: 0, y: 0, width: 320, height: Self.height))
        autoresizingMask = .flexibleWidth
        backgroundColor = .clear
        host.view.backgroundColor = .clear
        host.safeAreaRegions = []
        host.view.frame = bounds
        host.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        addSubview(host.view)
        compositionLabel.isHidden = true
        compositionLabel.accessibilityIdentifier = "composition"
        addSubview(compositionLabel)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let size = compositionLabel.sizeThatFits(CGSize(width: bounds.width - 2 * Self.margin, height: .infinity))
        let width = min(size.width, bounds.width - 2 * Self.margin)
        compositionLabel.frame = CGRect(x: (bounds.width - width) / 2, y: -size.height, width: width, height: size.height)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not used")
    }

    static let height: CGFloat = 56
    /// The room around its keys.
    static let margin: CGFloat = 6

    override var intrinsicContentSize: CGSize {
        CGSize(width: UIView.noIntrinsicMetric, height: Self.height)
    }
}
