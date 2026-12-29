// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: GPL-3.0-or-later

import RemoteDesktopCore
import RemoteDesktopInteraction
import RemoteDesktopRender
import SwiftUI
import UIKit
import MarionetteKit

/// The lower pane of a session: a trackpad, with or without the Mac keyboard on it.
///
/// Folded like a laptop, or upright, the deck fills the pane below the picture (``InputDeck``).
/// Otherwise it lies over the whole remote display, shown when the keyboard control chose the trackpad
/// or the Mac keyboard (``StageDeck``), and only the picture shows through. Over the system
/// keyboard, the room beside the picture is trackpad too.
struct InputDeck: View {
    let session: SessionModel
    @Environment(\.foldContext) private var fold

    var body: some View {
        if fold.pose == .docked {
            let surface = session.uiState.deckSurface ?? .keyboard
            DeckPanel(session: session, surface: surface)
                .modifier(DeckSettling(surface: surface))
        }
    }
}

/// The deck over the remote display, edge to edge whatever the safe area: the Mac keyboard on the
/// bottom edge, where the keyboard control's menu put it, and one trackpad in all the room that the
/// keys and the picture leave, the black beside the picture included.
struct StageDeck: View {
    let session: SessionModel
    /// What the camera housing takes at either side.
    let housing: ViewInsets
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let surface = session.shownDeckSurface
        GeometryReader { proxy in
            let size = ViewSize(width: proxy.size.width, height: proxy.size.height)
            let surround = surface == nil ? surround(in: size) : nil
            let overlap = DeckLayout.overlap(inStageOfHeight: size.height)
            ZStack {
                if let surface {
                    let layout = DeckLayout.overStage(
                        size,
                        picture: picture(in: size),
                        placement: session.uiState.keyboardPlacement,
                        showsKeys: surface == .keyboard,
                        housing: housing
                    )
                    DeckSurfaceView(session: session, layout: layout, showsKeys: surface == .keyboard, screen: CGRect(origin: .zero, size: proxy.size))
                        .background(alignment: .bottom) {
                            Color.black
                                .frame(height: overlap)
                                .accessibilityElement()
                                .accessibilityIdentifier("input-deck")
                        }
                        .onChange(of: overlap, initial: true) { _, overlap in session.setDeckOverlap(overlap) }
                        .modifier(DeckSettling(surface: surface))
                        .transition(.opacity)
                } else if let surround {
                    DeckSurfaceView(session: session, layout: surround, showsKeys: false, leavesPointer: true, screen: CGRect(origin: .zero, size: proxy.size))
                        .modifier(DeckSettling(surface: .trackpad))
                        .transition(.opacity)
                }
            }
            .animation(reduceMotion ? nil : .snappy, value: surface != nil)
            .animation(reduceMotion ? nil : .snappy, value: session.uiState.keyboardPlacement)
            // Out of the way only while the session is not live, the deck keeps its room, so that the
            // picture does not move there and back around a reconnection.
            .onChange(of: session.uiState.deckSurface == nil, initial: true) { _, clear in
                if clear { session.setDeckOverlap(0) }
            }
        }
    }

    /// The trackpad beside the picture, down to the system keyboard, while that is up.
    private func surround(in size: ViewSize) -> DeckLayout? {
        let ui = session.uiState
        guard ui.bottomObstruction > 0, session.phase == .connected, session.hasFirstFrame, !ui.isPasswordEntryPresented, session.externalDisplayMode != .externalOnly else { return nil }
        let covered = max(ui.shownObstruction, DeckLayout.margin + KeyboardAccessoryView.margin)
        let bottom = size.height - covered + KeyboardAccessoryView.margin - DeckLayout.keySpacing
        return .aroundPicture(ui.shownPicture, in: size, bottom: bottom)
    }

    /// With the picture on the monitor, what the screen says in its place has the room.
    private func picture(in size: ViewSize) -> ViewRect {
        session.externalDisplayMode == .externalOnly ? ViewRect(size: size) : session.uiState.viewport.contentFrame
    }
}

/// Keeps the deck from touches for a moment after it appears or goes between the keys and the trackpad.
/// A second quick tap on the control that did it would otherwise land on the trackpad or a key that has
/// just arrived under the finger, and reach the Mac.
private struct DeckSettling: ViewModifier {
    let surface: DeckSurface
    @State private var isSettled = false

    func body(content: Content) -> some View {
        content
            .allowsHitTesting(isSettled)
            .task(id: surface) {
                isSettled = false
                try? await Task.sleep(for: .milliseconds(600))
                if !Task.isCancelled { isSettled = true }
            }
    }
}

/// The deck in a pane of its own.
private struct DeckPanel: View {
    let session: SessionModel
    let surface: DeckSurface

    /// Where the trackpad ends upright, in the deck's coordinates, when the system keyboard is under it:
    /// as far above its bar's keys as keys are from each other.
    private func trackpadBottom(aboveKeyboardIn size: ViewSize) -> Double? {
        session.uiState.uprightKeyboardHeight.map { keyboard in
            (size.height + DeckLayout.margin - keyboard + KeyboardAccessoryView.margin - DeckLayout.keySpacing).rounded()
        }
    }

    var body: some View {
        let ui = session.uiState
        let isUpright = ui.isDeckUpright
        // Upright, the keys go down over the strip the system keeps at the bottom edge. They have a height
        // of their own, and the trackpad goes from one keyboard's to the other's.
        GeometryReader { outer in
            GeometryReader { proxy in
                let size = ViewSize(width: proxy.size.width, height: proxy.size.height)
                let isNarrow = size.width < DeckLayout.narrowWidth
                let keyboard = isNarrow ? (ui.isDeckFunctionLayerOn ? MacKeyboardLayout.narrowFunctionLayer : .narrow) : .ansi
                let bottom = trackpadBottom(aboveKeyboardIn: size)
                let layout = DeckLayout(
                    in: size,
                    keysAtBottom: isUpright,
                    bottomRowHeight: DeckLayout.uprightRowHeight(inWidth: size.width),
                    keyboard: isUpright ? keyboard : nil
                )
                DeckSurfaceView(
                    session: session,
                    layout: layout,
                    showsKeys: surface == .keyboard,
                    trackpadHeight: isUpright && !ui.isSystemKeyboardAside ? bottom ?? layout.trackpadRegions.first?.maxY : nil,
                    screen: isUpright
                        ? CGRect(x: 0, y: -outer.size.height, width: proxy.size.width, height: proxy.size.height + outer.size.height)
                        : nil
                )
            }
            .padding(.horizontal, DeckLayout.margin)
            // Upright, the gap to the picture is the deck's margin, as at its sides.
            .padding(.top, isUpright ? 5 : 8)
            .padding(.bottom, DeckLayout.margin)
            // Every region, not the container's alone: with a system keyboard up, the strip at the bottom
            // counts as the keyboard's, and the deck would rise and fall with it.
            .ignoresSafeArea(isUpright ? .all : .container, edges: isUpright ? [.horizontal, .bottom] : .horizontal)
        }
        // Edge to edge, like the system keyboard: the side strips the system keeps for its bars (the
        // closed iPhone Duo's) or its corners hold keys and trackpad too, not just the background.
        .ignoresSafeArea(.container, edges: .horizontal)
        // The deck is content, like a keyboard: an opaque surface, not glass.
        .background {
            Color.black
                .ignoresSafeArea()
                .accessibilityElement()
                .accessibilityIdentifier("input-deck")
                .accessibilityHidden(false)
        }
    }
}

/// What the deck draws: the trackpad alone, or the Mac keyboard with a trackpad in whatever room
/// the keys leave beside them. A finger that goes from there into the keys has the whole deck as a
/// trackpad until it lifts: the keys give way to it as the finger nears them, as the system
/// keyboard's do when its space bar is held.
private struct DeckSurfaceView: View {
    let session: SessionModel
    let layout: DeckLayout
    let showsKeys: Bool
    /// The height of the trackpad alone, when something is under it.
    var trackpadHeight: Double?
    /// A mouse or trackpad attached to this device goes on to the stage under the deck.
    var leavesPointer = false
    /// The screen, in the layout's coordinates, when the deck reaches its bottom edge.
    var screen: CGRect?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var isOverStage: Bool { layout.isOverStage }

    var body: some View {
        GeometryReader { proxy in
            let whole = ViewRect(x: 0, y: 0, width: proxy.size.width, height: min(trackpadHeight ?? .infinity, proxy.size.height))
            let isUpright = session.uiState.isDeckUpright
            let growth = session.uiState.deckTrackpadGrowth
            let trackpad = showsKeys || isOverStage ? layout.trackpadRegions : [whole]
            let inner = isOverStage ? screen?.insetBy(dx: DeckLayout.margin, dy: DeckLayout.margin) : screen
            ZStack(alignment: .topLeading) {
                TrackpadSurface(
                    renderer: session.trackpadRenderer,
                    regions: trackpad,
                    grownRegions: showsKeys ? layout.grownTrackpadRegions : nil,
                    growth: showsKeys ? growth : 0,
                    screen: isOverStage || !showsKeys ? inner : nil,
                    grownScreen: inner,
                    gridInset: isOverStage ? DeckLayout.margin : 0
                )
                if showsKeys {
                    // Faded out, the keys stay: one that is held when the trackpad grows over it is
                    // let go by its own finger. The deck's capture view reads all touches on them.
                    MacKeyboardView(session: session, layout: layout, screen: inner)
                        .placed(at: layout.keys)
                        .opacity(1 - growth)
                        .accessibilityHidden(growth >= 1)
                        .transition(.opacity)
                }
                InputCapture(
                    session: session,
                    surface: .deck,
                    accessibilityLabel: String(localized: "Trackpad"),
                    accessibilityHint: String(localized: "Works like a Mac trackpad."),
                    deckLayout: layout,
                    deckShowsKeys: showsKeys,
                    deckLeavesPointer: leavesPointer,
                    trackpadFrames: trackpad.map(CGRect.init)
                )
                // Upright, the control strip is a row in the trackpad's top right corner, off the picture.
                if isUpright, let top = trackpad.first, !session.uiState.isPasswordEntryPresented {
                    ControlStrip(session: session, isDeckRow: true)
                        .frame(width: top.width, height: top.height, alignment: .topTrailing)
                        .offset(x: top.x, y: top.y)
                }
                // Upright, the keys are always there, and over the stage the keyboard control is
                // always at hand: nothing to switch here.
                if !trackpad.isEmpty, !isUpright, !isOverStage {
                    TrackpadButton(session: session, showsKeys: showsKeys)
                        .placed(at: layout.trackpadButton)
                }
            }
            .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: growth)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: showsKeys)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.25), value: trackpad.first?.height)
        }
    }
}

private extension View {
    /// Puts the view at `rect` of a top-leading `ZStack`.
    func placed(at rect: ViewRect) -> some View {
        frame(width: rect.width, height: rect.height)
            .offset(x: rect.x, y: rect.y)
    }
}

/// The look of a trackpad on the deck, whatever its shape: regions that touch are drawn as one
/// dark surface with a Metal-rendered grid of spring-coupled dots that push, glow in colour and
/// ripple on tap. Touches are the deck's ``InputCapture``'s, which lies over all of it; what it
/// declines goes to the keys, never to this.
private struct TrackpadSurface: View {
    let renderer: TrackpadRenderer
    /// The resting trackpad regions, in the deck's coordinates.
    var regions: [ViewRect]
    /// The trackpad once grown over the Mac keyboard, when keys are shown.
    var grownRegions: [ViewRect]?
    /// How far the trackpad has grown over the keys, from 0 to 1.
    var growth = 0.0
    /// The screen less the deck's margin, when the resting trackpad reaches its corners.
    var screen: CGRect?
    /// The screen less the deck's margin, when the grown trackpad reaches its corners.
    var grownScreen: CGRect?
    /// Distance from the deck's bounds to the outer edge of the trackpad's dot grid.
    var gridInset: CGFloat = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// Deep charcoal so the resting dot grid and glowing touch field read clearly against the
    /// black tray and black key caps.
    private static let fillColor = Color(white: 0.09)
    private static let borderColor = Color(white: 1, opacity: 0.10)

    var body: some View {
        let screenRadius = MacKeyboardView.displayCornerRadius - DeckLayout.margin
        let baseOutline = TrackpadOutline(
            regions: regions.map(CGRect.init),
            screen: screen,
            screenRadius: screen == nil ? 0 : screenRadius
        )
        let grownOutline = grownRegions.map {
            TrackpadOutline(
                regions: $0.map(CGRect.init),
                screen: grownScreen,
                screenRadius: grownScreen == nil ? 0 : screenRadius
            )
        }
        ZStack {
            baseOutline.fill(Self.fillColor)
            if let grownOutline, growth > 0 {
                grownOutline.fill(Self.fillColor).opacity(growth)
            }
            // One GPU dot field serves the whole deck so growing over the keys or sliding the
            // system keyboard aside never shifts the grid or drops active glows and ripples.
            TrackpadFieldView(renderer: renderer, gridInset: gridInset, reducesMotion: reduceMotion)
                .mask {
                    ZStack {
                        baseOutline.fill(.white)
                        if let grownOutline, growth > 0 {
                            grownOutline.fill(.white).opacity(growth)
                        }
                    }
                }
            baseOutline.stroke(Self.borderColor, lineWidth: 0.5)
                .opacity(grownOutline == nil ? 1 : 1 - growth)
            if let grownOutline, growth > 0 {
                grownOutline.stroke(Self.borderColor, lineWidth: 0.5)
                    .opacity(growth)
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// Hosts ``TrackpadRenderer``'s Metal layer, matching its size and display scale to the deck.
private struct TrackpadFieldView: UIViewRepresentable {
    let renderer: TrackpadRenderer
    let gridInset: CGFloat
    let reducesMotion: Bool

    func makeUIView(context: Context) -> SurfaceView {
        SurfaceView()
    }

    func updateUIView(_ view: SurfaceView, context: Context) {
        view.configure(renderer: renderer, gridInset: gridInset, reducesMotion: reducesMotion)
    }

    static func dismantleUIView(_ view: SurfaceView, coordinator: ()) {
        view.detach()
    }

    final class SurfaceView: UIView {
        private var renderer: TrackpadRenderer?
        private var gridInset: CGFloat = 0

        override init(frame: CGRect) {
            super.init(frame: frame)
            backgroundColor = .clear
            isOpaque = false
            isUserInteractionEnabled = false
            isAccessibilityElement = false
            registerForTraitChanges([UITraitDisplayScale.self]) { (self: SurfaceView, _) in
                self.updateLayout()
            }
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) {
            fatalError("init(coder:) is not used")
        }

        func configure(renderer: TrackpadRenderer, gridInset: CGFloat, reducesMotion: Bool) {
            let needsAttach = self.renderer !== renderer || renderer.layer.superlayer !== layer
            let insetChanged = self.gridInset != gridInset
            self.renderer = renderer
            self.gridInset = gridInset
            renderer.setReducesMotion(reducesMotion)
            if needsAttach {
                renderer.layer.removeFromSuperlayer()
                layer.addSublayer(renderer.layer)
                renderer.setAttached(window != nil)
                setNeedsLayout()
            } else if insetChanged {
                updateLayout()
            }
        }

        func detach() {
            if let renderer, renderer.layer.superlayer === layer {
                renderer.setAttached(false)
            }
            renderer = nil
        }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            guard let renderer else { return }
            if window != nil {
                if renderer.layer.superlayer !== layer {
                    renderer.layer.removeFromSuperlayer()
                    layer.addSublayer(renderer.layer)
                }
                renderer.setAttached(true)
                updateLayout()
            } else if renderer.layer.superlayer === layer {
                renderer.setAttached(false)
            }
        }

        override func layoutSubviews() {
            super.layoutSubviews()
            updateLayout()
        }

        private func updateLayout() {
            guard let renderer, bounds.width >= 1, bounds.height >= 1 else { return }
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            renderer.layer.frame = bounds
            CATransaction.commit()

            let scale = window?.screen.scale ?? max(traitCollection.displayScale, 1)
            let maxFPS = window?.screen.maximumFramesPerSecond ?? 120
            let insetX = min(gridInset, max(0, (bounds.width - 1) / 2))
            let insetY = min(gridInset, max(0, (bounds.height - 1) / 2))
            let gridRect = bounds.insetBy(dx: insetX, dy: insetY)
            renderer.setLayout(
                viewportSize: bounds.size,
                gridRect: gridRect,
                pixelsPerPoint: scale,
                maximumFramesPerSecond: maxFPS
            )
        }
    }
}

/// The outline of rectangles that overlap or touch, as one shape with rounded corners, inner ones too.
struct TrackpadOutline: Shape {
    var regions: [CGRect]
    var screen: CGRect?
    var screenRadius = 0.0

    static let radius = MacKeyboardView.cornerRadius

    /// A trackpad in one part grows and shrinks at its bottom edge.
    nonisolated var animatableData: Double {
        get { regions.count == 1 ? regions[0].height : 0 }
        set { if regions.count == 1 { regions[0].size.height = newValue } }
    }

    nonisolated func path(in rect: CGRect) -> Path {
        guard let first = regions.first else { return Path() }
        let union = regions.dropFirst().reduce(Path(first)) { $0.union(Path($1)) }
        var result = Path()
        for corners in Self.outlines(of: union) where corners.count >= 4 {
            let count = corners.count
            for index in corners.indices {
                let corner = corners[index], before = corners[(index + count - 1) % count], after = corners[(index + 1) % count]
                let room = min(hypot(corner.x - before.x, corner.y - before.y), hypot(after.x - corner.x, after.y - corner.y)) / 2
                let radius = min(isScreenCorner(corner) ? max(Self.radius, screenRadius) : Self.radius, room)
                if index == 0 { result.move(to: CGPoint(x: (before.x + corner.x) / 2, y: (before.y + corner.y) / 2)) }
                result.addArc(tangent1End: corner, tangent2End: after, radius: radius)
            }
            result.closeSubpath()
        }
        return result
    }

    private nonisolated func isScreenCorner(_ point: CGPoint) -> Bool {
        guard let screen else { return false }
        return min(abs(point.x - screen.minX), abs(point.x - screen.maxX)) < 1 && min(abs(point.y - screen.minY), abs(point.y - screen.maxY)) < 1
    }

    /// The corners of each closed line of `path`, which is made of straight lines, without the points
    /// where it goes straight on.
    private nonisolated static func outlines(of path: Path) -> [[CGPoint]] {
        var lines: [[CGPoint]] = []
        path.forEach { element in
            switch element {
            case .move(let point): lines.append([point])
            case .line(let point): lines[lines.count - 1].append(point)
            default: break
            }
        }
        return lines.map { points in
            var distinct: [CGPoint] = []
            for point in points where distinct.last.map({ hypot($0.x - point.x, $0.y - point.y) > 0.5 }) ?? true { distinct.append(point) }
            if let first = distinct.first, let last = distinct.last, distinct.count > 1, hypot(first.x - last.x, first.y - last.y) <= 0.5 { distinct.removeLast() }
            let count = distinct.count
            return distinct.indices.compactMap { index in
                let a = distinct[(index + count - 1) % count], b = distinct[index], c = distinct[(index + 1) % count]
                let turn = (b.x - a.x) * (c.y - b.y) - (b.y - a.y) * (c.x - b.x)
                return abs(turn) > 0.5 ? b : nil
            }
        }
    }
}

/// Goes between the Mac keyboard and the trackpad alone, with the glyphs the keyboard control has
/// for the two. It lies on the trackpad, in the same place either way; a finger moving the pointer
/// passes over it, and only one that starts on it presses it.
private struct TrackpadButton: View {
    let session: SessionModel
    let showsKeys: Bool

    var body: some View {
        let panel: InputPanel = showsKeys ? .trackpad : .deckKeyboard
        let symbol = ControlStrip.symbol(for: panel)
        Button {
            session.setInputPanel(panel)
        } label: {
            Image(systemName: symbol)
                .font(.system(.callout, design: .rounded).weight(.medium))
        }
        .buttonStyle(KeyCapButtonStyle())
        // The button is as small as a key, so it stops growing where the keys' legends do.
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .accessibilityLabel(panel.title)
        .accessibilityShowsLargeContentViewer { Label(panel.title, systemImage: symbol) }
        .accessibilityIdentifier(showsKeys ? "expand-trackpad" : "show-mac-keyboard")
    }
}
