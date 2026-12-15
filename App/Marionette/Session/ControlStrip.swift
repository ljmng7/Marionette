// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: GPL-3.0-or-later

import RemoteDesktopCore
import RemoteDesktopInteraction
import SwiftUI
import UIKit
import MarionetteKit

/// The session's controls: Liquid Glass floating over the remote display, always above the keyboard
/// or the deck.
///
/// Three buttons stay in a column halfway down the right edge, by the thumb: the fold button, and
/// below it, in a capsule of their own, the touch mode and the keyboard. The fold button opens the
/// rest of the controls as a row to its left, so the three never move. Over a keyboard or the deck the
/// column is centred in the height left. Over the Mac keyboard on an iPhone's side it closes up to fit
/// there, out of the trackpad's way; where even that is too tall, the capsule goes beside the fold
/// button. ``TransferIndicator`` joins the row while files move.
///
/// Upright the two that are left are a row in the top right corner of the deck's trackpad, off the
/// picture: there is no touch mode, since the picture is touched there and the trackpad is the mouse.
struct ControlStrip: View {
    let session: SessionModel
    /// The whole stage's height, and how much of its top the status bar and camera housing take.
    var stageHeight: CGFloat = 0
    var topInset: CGFloat = 0
    var leadingInset: CGFloat = 0
    var trailingInset: CGFloat = 0
    /// On the upright deck's trackpad.
    var isDeckRow = false

    @Namespace private var glass
    @Environment(\.openWindow) private var openWindow
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.foldContext) private var fold

    private static let margin: CGFloat = 10
    /// From the edges of the upright deck's trackpad.
    private static let deckInset: CGFloat = 8
    private static let spacing: CGFloat = 10
    /// The fold button, the gap and the two buttons' capsule.
    private static let columnHeight: CGFloat = 44 + spacing + 102
    /// The column closed up, without the gaps: three buttons and the divide between the last two.
    private static let closedColumnHeight: CGFloat = 44 + 90
    private static let closedSpacing: ClosedRange<CGFloat> = 4...spacing

    /// Held like a book, the fold runs down the screen: the strip keeps to the half after it rather
    /// than sit across it.
    private var foldClearance: CGFloat {
        guard fold.pose == .book, let division = fold.division else { return 0 }
        return division.maxX + 8
    }

    /// Whether the strip reaches the stage's top right corner, where the magnifier has its button too:
    /// over a keyboard on an iPhone's side the column is as tall as the room above.
    static func takesCorner(in session: SessionModel, stageHeight: CGFloat) -> Bool {
        let ui = session.uiState
        guard !ui.isDeckUpright, ui.bottomObstruction > 0 else { return false }
        if session.shownDeckSurface == .keyboard, ui.keyboardPlacement == .left { return false }
        return stageHeight - ui.bottomObstruction < columnHeight + 2 * (44 + spacing)
    }

    /// What a button takes of the room beside it.
    static let buttonWidth: CGFloat = 44 + spacing

    /// The deck has only trackpad on the strip's side: the strip stays where it is, over that.
    private var clearsNothing: Bool {
        switch session.shownDeckSurface {
        case .trackpad: true
        case .keyboard: session.uiState.keyboardPlacement == .left
        case nil: false
        }
    }

    var body: some View {
        let ui = session.uiState
        let collapsed = ui.areControlsCollapsed
        let obstruction = clearsNothing ? 0 : ui.bottomObstruction
        let bottom = max(obstruction + 8, Self.margin)
        let hasRoom = !isDeckRow && stageHeight - max(topInset, Self.margin) - bottom >= Self.columnHeight
        // What is over and under the closed column is as much as the gap in it.
        let gap = (stageHeight - topInset - obstruction - Self.closedColumnHeight) / 3
        let isClosed = !hasRoom && !isDeckRow && gap >= Self.closedSpacing.lowerBound
        let isColumn = hasRoom || isClosed
        let spacing = isClosed ? min(gap, Self.closedSpacing.upperBound) : Self.spacing
        let layout = isColumn
            ? AnyLayout(VStackLayout(alignment: .trailing, spacing: spacing))
            : AnyLayout(HStackLayout(spacing: Self.spacing))
        let top = obstruction > 0 ? max(topInset, Self.margin) : Self.margin
        layout {
            // Glass in one container flows together: the capsule stays out of this one, so that the
            // controls come out of the fold button alone.
            GlassEffectContainer(spacing: Self.spacing) {
                foldingRow(collapsed: collapsed)
                    // Without this the fold button's accessibility frame takes in the whole row.
                    .accessibilityElement(children: .contain)
            }
            if isDeckRow {
                inputPanelButton
                    .glassEffect(.regular.interactive(), in: .circle)
            } else {
                inputControls(vertical: isColumn, isClosed: isClosed)
            }
        }
        .padding(.leading, isDeckRow ? Self.deckInset : max(12 + leadingInset, foldClearance))
        .padding(.trailing, isDeckRow ? Self.deckInset : max(trailingInset, Self.margin))
        .padding(.top, isDeckRow ? Self.deckInset : isClosed ? topInset : top)
        .padding(.bottom, isDeckRow ? Self.deckInset : isClosed ? obstruction : bottom)
        // The whole stage, so that the caller's `ignoresSafeArea` measures from the screen's edge.
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: isDeckRow ? .topTrailing : isColumn ? .trailing : .bottomTrailing)
        .animation(reduceMotion ? nil : .smooth(duration: 0.4), value: collapsed)
        .animation(reduceMotion ? nil : .smooth(duration: 0.4), value: isColumn)
        .animation(reduceMotion ? nil : .smooth(duration: 0.3), value: session.transfers.hasActivity)
        .animation(reduceMotion ? nil : .snappy, value: bottom)
        // Like the session's title bar, the strip is dark glass with light glyphs in either
        // appearance: it floats over a remote screen and its black surround, and has to read on both.
        .environment(\.colorScheme, .dark)
    }

    // MARK: Pieces

    /// The fold button, with what it folds away to its left.
    private func foldingRow(collapsed: Bool) -> some View {
        HStack(spacing: Self.spacing) {
            if session.transfers.hasActivity {
                StripTransferIndicator(session: session)
                    .glassEffectID("transfers", in: glass)
            }
            if !collapsed {
                ViewThatFits(in: .horizontal) {
                    controls(compact: false)
                    controls(compact: true)
                }
            }
            foldButton(collapsed: collapsed)
        }
    }

    /// Touch mode and keyboard, always at hand.
    private func inputControls(vertical: Bool, isClosed: Bool) -> some View {
        let layout = vertical ? AnyLayout(VStackLayout(spacing: 2)) : AnyLayout(HStackLayout(spacing: 2))
        return layout {
            inputModeButton
            inputPanelButton
        }
        .padding(vertical ? .vertical : .horizontal, isClosed ? 0 : 6)
        .glassEffect(.regular.interactive(), in: .capsule)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("input-controls")
    }

    private func foldButton(collapsed: Bool) -> some View {
        let symbol = collapsed ? "chevron.backward" : "chevron.forward"
        return Button {
            session.setControlsCollapsed(!collapsed)
        } label: {
            glyph(symbol)
        }
        .buttonStyle(.plain)
        .glassEffect(.regular.interactive(), in: .circle)
        .glassEffectID("fold", in: glass)
        .accessibilityLabel(collapsed ? "Show Controls" : "Hide Controls")
        .accessibilityShowsLargeContentViewer { Label(collapsed ? "Show Controls" : "Hide Controls", systemImage: symbol) }
        .accessibilityIdentifier(collapsed ? "expand-controls" : "collapse-controls")
    }

    private func controls(compact: Bool) -> some View {
        let ui = session.uiState
        return HStack(spacing: 2) {
            if session.acceptsInput {
                SessionPasteControl(session: session)
                StripDivider()
            }
            // Screen Sharing's two zooms: Scale to Fit, which keeps the picture fitted through
            // rotations and folds, and Actual Size, a zoom like any other.
            if !compact {
                item("Actual Size", systemImage: "1.magnifyingglass") { session.setZoomMode(.actualSize) }
                    .accessibilityIdentifier("actual-size")
            }
            item("Scale to Fit", systemImage: "arrow.up.left.and.down.right.magnifyingglass") { session.setScaleToFit(true) }
                .disabled(ui.zoomMode == .fit)
                .accessibilityIdentifier("scale-to-fit")
            item("Magnifier", systemImage: "plus.magnifyingglass") { session.setMagnifying(!ui.isMagnifying) }
                .background { if ui.isMagnifying { Circle().fill(.white.opacity(0.25)).padding(3) } }
                .disabled(session.phase != .connected || session.externalDisplayMode == .externalOnly)
                .accessibilityAddTraits(ui.isMagnifying ? .isSelected : [])
                .accessibilityIdentifier("magnifier")
            StripDivider()
            moreMenu
        }
        .padding(.horizontal, 6)
        .glassEffect(.regular, in: .capsule)
        .glassEffectID("controls", in: glass)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("control-strip")
    }

    private func glyph(_ systemImage: String) -> some View {
        ControlStripGlyph(systemImage: systemImage)
    }

    /// The strip cannot grow with the text size, so each glyph offers the Large Content Viewer.
    private func item(_ title: LocalizedStringKey, systemImage: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { glyph(systemImage) }
            .buttonStyle(StripButtonStyle())
            .accessibilityLabel(title)
            .accessibilityShowsLargeContentViewer { Label(title, systemImage: systemImage) }
    }

    private var inputModeButton: some View {
        let mode = session.uiState.inputMode
        return item("Touch Mode", systemImage: mode == .touch ? "hand.point.up.left.fill" : "cursorarrow") {
            session.toggleInputMode()
        }
        .accessibilityValue(mode == .touch ? "Direct Input" : "Trackpad")
        .accessibilityHint("Switches between touching the screen directly and using it as a trackpad")
        .accessibilityIdentifier("toggle-input-mode")
        // The picture is on the monitor: this screen can only be a trackpad.
        .disabled(session.externalDisplayMode == .externalOnly)
    }

    /// A press shows or hides the keyboard (the last shown, or the Settings default); a long press
    /// chooses one. Docked, a press switches between trackpad and Mac keyboard, and the other options are
    /// disabled. Upright a keyboard is always up, and a press switches between the two.
    private var inputPanelButton: some View {
        let ui = session.uiState
        let panel = ui.isDeckUpright ? ui.uprightKeyboard : ui.inputPanel
        // No Large Content Viewer here, unlike the other glyphs: it is shown by holding, and holding
        // this one opens its menu.
        // The glyph is the panel on screen, or the one a press brings up: never a "hide" glyph.
        return Button {
            session.toggleInputPanel()
        } label: {
            glyph(Self.symbol(for: ui.isDeckUpright ? panel : session.panelForKeyboardControl))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("On-Screen Input")
        .accessibilityValue(panel.title)
        .accessibilityHint(ui.isDeckUpright
            ? "Switches between the system keyboard and the Mac keyboard"
            : ui.isDeckDocked
            ? "Switches the lower screen between the trackpad and the Mac keyboard"
            : "Shows or hides the on-screen input. Press and hold to choose input type")
        .accessibilityIdentifier("input-panel")
        .contextMenu { inputPanelMenu }
        .disabled(!session.acceptsInput)
    }

    @ViewBuilder
    private var inputPanelMenu: some View {
        let ui = session.uiState
        if ui.isDeckUpright {
            ForEach(InputPanel.keyboards.reversed(), id: \.self) { option in
                choice(option.title, symbol: Self.symbol(for: option), isOn: ui.uprightKeyboard == option) { session.setUprightKeyboard(option) }
            }
        } else if ui.isDeckDocked {
            ForEach(InputPanel.allCases, id: \.self) { option in
                choice(option.title, symbol: Self.symbol(for: option), isOn: ui.inputPanel == option) { session.setInputPanel(option) }
                    .disabled(!option.isAvailableDocked)
            }
        } else {
            ForEach(KeyboardPlacement.allCases, id: \.self) { placement in
                choice(placement.keyboardTitle, symbol: Self.symbol(for: placement), isOn: ui.inputPanel == .deckKeyboard && ui.keyboardPlacement == placement) {
                    session.showMacKeyboard(at: placement)
                }
            }
            ForEach([InputPanel.systemKeyboard, .hidden], id: \.self) { option in
                choice(option.title, symbol: Self.symbol(for: option), isOn: ui.inputPanel == option) { session.setInputPanel(option) }
            }
        }
    }

    private func choice(_ title: String, symbol: String, isOn: Bool, select: @escaping () -> Void) -> some View {
        Toggle(isOn: Binding(get: { isOn }, set: { if $0 { select() } })) { Label(title, systemImage: symbol) }
    }

    /// The glyph for a panel, here and on the deck's own button.
    static func symbol(for panel: InputPanel) -> String {
        switch panel {
        case .trackpad: "rectangle.and.hand.point.up.left"
        case .deckKeyboard: "command.square"
        case .systemKeyboard: "keyboard"
        case .hidden: "keyboard.chevron.compact.down"
        }
    }

    private static func symbol(for placement: KeyboardPlacement) -> String {
        switch placement {
        case .left: "rectangle.inset.bottomleft.filled"
        case .full: "rectangle.bottomthird.inset.filled"
        case .right: "rectangle.inset.bottomright.filled"
        }
    }

    // MARK: More

    private var moreMenu: some View {
        Menu {
            if hasViewMenu {
                Menu("View", systemImage: "display.2") { viewMenuContent }
                    .accessibilityIdentifier("view-menu")
            }
            if !session.features.qualityPresets.isEmpty {
                Picker("Quality", systemImage: "dial.medium", selection: Binding(get: { session.quality }, set: { session.setQuality($0) })) {
                    ForEach(session.features.qualityPresets, id: \.self) { preset in
                        Text(preset == .adaptive ? "Adaptive Quality" : "Full Quality").tag(preset)
                    }
                }
                .pickerStyle(.menu)
                .accessibilityIdentifier("quality-menu")
            }
            if session.offersHDR {
                // Screen Sharing's symbol for the same setting. Off and disabled where HDR cannot
                // happen; the choice itself is kept for when it can.
                Toggle("High Dynamic Range", systemImage: "square.stack.3d.up", isOn: Binding(get: { session.isHDREnabled && session.isHDRAvailable }, set: { session.setHDREnabled($0) }))
                    .disabled(!session.isHDRAvailable)
                    .accessibilityIdentifier("high-dynamic-range")
            }
            if !session.features.remoteActions.isEmpty || session.features.curtain != .unavailable(.notSupportedByBackend) {
                Section("On the Computer") {
                    ForEach(session.features.remoteActions, id: \.self) { action in
                        Button(action.title, systemImage: action.symbolName) { session.perform(action) }
                    }
                    curtainControl
                }
            }
            Menu("Keyboard Shortcuts", systemImage: "command") {
                ForEach(ShortcutCatalog.Category.allCases, id: \.self) { category in
                    Section(category.title) {
                        ForEach(ShortcutCatalog.shortcuts(in: category)) { shortcut in
                            Button("\(shortcut.title)  \(shortcut.symbols)") { session.perform(shortcut) }
                        }
                    }
                }
            }
            .disabled(!session.acceptsInput)
            Button("Files…", systemImage: "folder") { session.setFilesPresented(true) }
                .accessibilityIdentifier("open-files")
            if session.features.audio.isAvailable {
                Toggle("Mute Sound", systemImage: "speaker.slash", isOn: Binding(get: { session.isAudioMuted }, set: { session.setAudioMuted($0) }))
            }
            Section {
                Button("Disconnect", systemImage: "xmark.circle", role: .destructive) { session.disconnect() }
            }
        } label: {
            glyph("ellipsis")
        }
        // A menu's label takes the accent colour by default; on the strip every glyph is the same.
        .tint(.primary)
        .accessibilityLabel("More")
        .accessibilityShowsLargeContentViewer { Label("More", systemImage: "ellipsis") }
        .accessibilityIdentifier("more-menu")
    }

    /// Curtain mode hides the computer's own screen.
    @ViewBuilder
    private var curtainControl: some View {
        switch session.features.curtain {
        case .available:
            Toggle("Curtain Mode", systemImage: "lock.display", isOn: Binding(get: { session.features.isCurtained }, set: { session.setCurtained($0) }))
                .accessibilityIdentifier("curtain-mode")
        case .unavailable(.notSupportedByBackend):
            EmptyView()
        case .unavailable(let reason):
            // A menu shows the second text as a subtitle, which wraps.
            Button {} label: {
                Label {
                    Text("Curtain Mode")
                    Text(reason.explanation)
                } icon: {
                    Image(systemName: "lock.display")
                }
            }
            .disabled(true)
        }
    }

    private var hasViewMenu: Bool {
        session.layout.displays.count > 1 || !session.availableExternalDisplayModes.isEmpty
    }

    @ViewBuilder
    private var viewMenuContent: some View {
        if session.layout.displays.count > 1 {
            Picker("Display", selection: Binding(get: { session.selectedDisplay?.id }, set: { if let id = $0 { session.selectDisplay(id) } })) {
                ForEach(session.layout.displays) { display in
                    Label(display.name, systemImage: "display").tag(Optional(display.id))
                }
            }
        }
        if session.layout.displays.count > 1, ExternalDisplayController.shared.offersDisplayWindow {
            Button("Show Other Display in New Window", systemImage: "macwindow.badge.plus") {
                let other = session.layout.displays.first { $0.id != session.selectedDisplay?.id } ?? session.layout.displays[0]
                openWindow(id: "session", value: SessionWindowID(sessionID: session.id, displayID: other.id.rawValue))
            }
            .accessibilityIdentifier("open-display-window")
        }
        if !session.availableExternalDisplayModes.isEmpty {
            Section(ExternalDisplayController.shared.isWindow ? "Other Window" : "External Display") {
                Picker("External Display", selection: Binding(get: { session.externalDisplayMode }, set: { session.setExternalDisplayMode($0) })) {
                    ForEach(session.availableExternalDisplayModes, id: \.self) { mode in
                        Label(mode.title, systemImage: mode.symbolName).tag(mode)
                    }
                }
                .pickerStyle(.inline)
                .accessibilityIdentifier("external-display-mode")
            }
        }
    }
}

/// A plain glyph button that dims while it cannot be used, as the system's bar buttons do.
struct StripButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(isEnabled ? (configuration.isPressed ? 0.6 : 1) : 0.35)
    }
}

private struct StripDivider: View {
    var body: some View {
        Capsule()
            .fill(.white.opacity(0.25))
            .frame(width: 1, height: 22)
            .padding(.horizontal, 4)
            .accessibilityHidden(true)
    }
}

/// A view of its own so that progress, which changes many times a second, redraws only this and not
/// the strip and its menus.
private struct StripTransferIndicator: View {
    let session: SessionModel

    var body: some View {
        if let activity = session.transfers.activity {
            TransferIndicator(activity: activity) { session.setFilesPresented(true) }
        }
    }
}

/// A glyph on the control strip, sized like a bar button's.
struct ControlStripGlyph: View {
    let systemImage: String

    var body: some View {
        Image(systemName: systemImage)
            .font(.system(size: 19, weight: .medium))
            .foregroundStyle(.primary)
            // 44 points where there is room; a little less on the narrowest phones, where the strip
            // would otherwise run past the screen's edges.
            .frame(minWidth: 36, idealWidth: 44, maxWidth: 44, minHeight: 36, idealHeight: 44, maxHeight: 44)
            .contentShape(.rect)
    }
}
