// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: GPL-3.0-or-later

import RemoteDesktopCore
import RemoteDesktopInteraction
import SwiftUI
import MarionetteKit

/// The lower pane of a session: a trackpad, with or without the Mac keyboard on it.
///
/// Folded like a laptop, the deck always fills the pane below the fold. Otherwise it is a panel over
/// the bottom of the remote display, shown when the keyboard control chose the trackpad or the Mac
/// keyboard. The deck stays in the view tree; only what it draws changes.
struct InputDeck: View {
    let session: SessionModel
    @Environment(\.foldContext) private var fold
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// The deck takes no touches for a moment after it appears or goes between the keys and the
    /// trackpad. A second quick tap on the control that did it (the keyboard control, which moves up
    /// to make room, or the trackpad's button) would otherwise land on the trackpad or a key that
    /// has just arrived under the finger, and reach the Mac.
    @State private var isSettled = true

    private var isDocked: Bool { fold.pose == .docked }

    var body: some View {
        let surface = isDocked ? session.uiState.deckSurface : session.shownDeckSurface
        GeometryReader { proxy in
            Group {
                if isDocked {
                    DeckPanel(session: session, surface: surface ?? .keyboard)
                } else if let surface {
                    // Room for five rows of keys and the function row. The trackpad alone is the
                    // same height, so going between the two leaves the remote picture where it is.
                    let height = min(380, max(270, proxy.size.height * 0.48))
                    DeckPanel(session: session, surface: surface)
                        .frame(height: height)
                        .frame(maxHeight: .infinity, alignment: .bottom)
                        .onChange(of: height + proxy.safeAreaInsets.bottom, initial: true) { _, overlap in
                            session.setDeckOverlap(overlap)
                        }
                        .transition(.move(edge: .bottom))
                }
            }
            .animation(reduceMotion ? nil : .snappy, value: surface != nil)
            // Out of the way only while the session is not live, the deck keeps its room, so that the
            // picture does not move there and back around a reconnection.
            .onChange(of: isDocked || session.uiState.deckSurface == nil, initial: true) { _, clear in
                if clear { session.setDeckOverlap(0) }
            }
        }
        // With nothing to draw, the deck must not take touches meant for the remote display.
        .allowsHitTesting((isDocked || surface != nil) && isSettled)
        .task(id: surface) {
            guard isDocked || surface != nil else {
                isSettled = true
                return
            }
            isSettled = false
            try? await Task.sleep(for: .milliseconds(600))
            if !Task.isCancelled { isSettled = true }
        }
    }
}

/// What the deck draws: the trackpad alone, or the Mac keyboard with a trackpad in whatever room
/// the keys leave beside them. A finger that goes from there into the keys has the whole deck as a
/// trackpad until it lifts: the keys give way to it as the finger nears them, as the system
/// keyboard's do when its space bar is held.
private struct DeckPanel: View {
    let session: SessionModel
    let surface: DeckSurface
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var glow = TrackpadGlow()

    var body: some View {
        let isUpright = session.uiState.isDeckUpright
        // Upright, the keys go down over the strip the system keeps at the bottom edge, and the
        // rows share its height. With the system keyboard up beneath, the deck stops above it.
        let takesBottom = isUpright && !session.uiState.uprightKeepsSystemKeyboard
        GeometryReader { outer in
            panel(isUpright: isUpright, bottomInset: takesBottom ? outer.safeAreaInsets.bottom : 0)
                .ignoresSafeArea(.container, edges: takesBottom ? [.horizontal, .bottom] : .horizontal)
        }
        .ignoresSafeArea(.container, edges: .horizontal)
        // The deck is content, like a keyboard: an opaque surface, not glass.
        .background {
            // Upright, the trackpad and keys stand on the black around the picture.
            (isUpright ? Color.black : Color(uiColor: .secondarySystemBackground))
                .ignoresSafeArea()
                .accessibilityElement()
                .accessibilityIdentifier("input-deck")
                .accessibilityHidden(false)
        }
    }

    private func panel(isUpright: Bool, bottomInset: Double) -> some View {
        GeometryReader { proxy in
            let whole = ViewRect(x: 0, y: 0, width: proxy.size.width, height: proxy.size.height)
            let layout = DeckLayout(in: whole.size, keysAtBottom: isUpright, extraKeyHeight: bottomInset)
            let growth = session.uiState.deckTrackpadGrowth
            let showsKeys = surface == .keyboard
            let trackpad = showsKeys ? layout.trackpadRegions : [whole]
            ZStack(alignment: .topLeading) {
                if showsKeys {
                    ForEach(layout.trackpadRegions, id: \.self) { region in
                        TrackpadSurface(glow: glow, origin: CGPoint(x: region.x, y: region.y)).placed(at: region)
                    }
                    // Faded out, the keys stay: one that is held when the trackpad grows over it is
                    // let go by its own finger. The deck's capture view reads all touches on them.
                    MacKeyboardView(session: session, layout: layout)
                        .placed(at: layout.keys)
                        .opacity(1 - growth)
                        .accessibilityHidden(growth >= 1)
                        .transition(.opacity)
                    if growth > 0 {
                        TrackpadSurface(glow: glow).opacity(growth)
                    }
                } else {
                    TrackpadSurface(glow: glow).transition(.opacity)
                }
                InputCapture(
                    session: session,
                    surface: .deck,
                    accessibilityLabel: String(localized: "Trackpad"),
                    accessibilityHint: String(localized: "Works like a Mac trackpad."),
                    deckLayout: layout,
                    deckShowsKeys: showsKeys,
                    trackpadFrames: trackpad.map(CGRect.init),
                    onDeckTouches: { [glow] samples in
                        glow.track(samples, startingIn: showsKeys ? trackpad.map(CGRect.init) : [CGRect(origin: .zero, size: proxy.size)])
                    }
                )
                // Upright, the control strip is a row in the trackpad's top right corner, off the picture.
                if isUpright, let top = trackpad.first, !session.uiState.isPasswordEntryPresented {
                    ControlStrip(session: session, isDeckRow: true)
                        .frame(width: top.width, height: top.height, alignment: .topTrailing)
                        .offset(x: top.x, y: top.y)
                }
                // Upright, the keys are always there: nothing to switch.
                if !trackpad.isEmpty, !isUpright {
                    TrackpadButton(session: session, showsKeys: showsKeys)
                        .placed(at: layout.trackpadButton)
                }
            }
            .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: growth)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: showsKeys)
        }
        // Edge to edge, like the system keyboard: the side strips the system keeps for its bars (the
        // closed iPhone Duo's) or its corners hold keys and trackpad too, not just the background.
        .padding(.horizontal, 6)
        // Upright, the gap to the picture is the deck's margin, as at its sides.
        .padding(.top, isUpright ? 5 : 8)
        .padding(.bottom, 6)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private extension View {
    /// Puts the view at `rect` of a top-leading `ZStack`.
    func placed(at rect: ViewRect) -> some View {
        frame(width: rect.width, height: rect.height)
            .offset(x: rect.x, y: rect.y)
    }
}

/// The look of a trackpad on the deck, whatever its size. Touches are the deck's ``InputCapture``'s,
/// which lies over all of it; what it declines goes to the keys, never to this.
private struct TrackpadSurface: View {
    var glow: TrackpadGlow?
    /// Where the surface's top left lies in the deck, whose coordinates the glow's fingers are in.
    var origin: CGPoint = .zero

    var body: some View {
        RoundedRectangle(cornerRadius: 14)
            .fill(Color(uiColor: .tertiarySystemBackground))
            // A faint grid of dots, so the surface reads as something to touch; under a finger they
            // swell and brighten.
            .overlay {
                TimelineView(.animation(paused: glow?.fingers.isEmpty ?? true)) { timeline in
                    Canvas { context, size in
                        draw(in: &context, size: size, now: timeline.date.timeIntervalSinceReferenceDate)
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 14))
            }
            .overlay { RoundedRectangle(cornerRadius: 14).strokeBorder(.separator, lineWidth: 0.5) }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }

    private func draw(in context: inout GraphicsContext, size: CGSize, now: TimeInterval) {
        let spacing = 14.0
        let lights = (glow?.fingers.values.map { $0 } ?? []).compactMap { finger -> (CGPoint, Double)? in
            let strength = finger.strength(at: now)
            guard strength > 0 else { return nil }
            return (CGPoint(x: finger.location.x - origin.x, y: finger.location.y - origin.y), strength)
        }
        let reach = TrackpadGlow.reach
        let accent = Color.primary
        var y = spacing / 2
        while y < size.height {
            var x = spacing / 2
            while x < size.width {
                var lit = 0.0
                for (point, strength) in lights {
                    let distance = hypot(point.x - x, point.y - y)
                    guard distance < reach else { continue }
                    let t = 1 - distance / reach
                    lit = max(lit, t * t * (3 - 2 * t) * strength)
                }
                let radius = 0.9 + 1.8 * lit
                let dot = Path(ellipseIn: CGRect(x: x - radius, y: y - radius, width: radius * 2, height: radius * 2))
                if lit < 1 { context.fill(dot, with: .color(.primary.opacity(0.12 * (1 - lit)))) }
                if lit > 0 { context.fill(dot, with: .color(accent.opacity(0.9 * lit))) }
                x += spacing
            }
            y += spacing
        }
    }
}

/// The fingers on the deck's trackpad, for the glow they leave in its dots. A finger that starts on
/// the keys has none.
@MainActor @Observable
private final class TrackpadGlow {
    struct Finger {
        var location: CGPoint
        var began: TimeInterval
        var ended: TimeInterval?

        func strength(at now: TimeInterval) -> Double {
            let rise = min(1, max(0, (now - began) / TrackpadGlow.rise))
            guard let ended else { return rise }
            return rise * max(0, 1 - (now - ended) / TrackpadGlow.fade)
        }
    }

    nonisolated static let reach = 64.0
    nonisolated static let rise = 0.12
    nonisolated static let fade = 0.4

    private(set) var fingers: [Int: Finger] = [:]

    func track(_ samples: [TouchSample], startingIn frames: [CGRect]) {
        let now = Date.timeIntervalSinceReferenceDate
        for sample in samples {
            let point = CGPoint(x: sample.location.x, y: sample.location.y)
            switch sample.phase {
            case .began:
                guard frames.contains(where: { $0.contains(point) }) else { continue }
                fingers[sample.id] = Finger(location: point, began: now)
            case .moved:
                fingers[sample.id]?.location = point
            case .ended, .cancelled:
                guard fingers[sample.id] != nil else { continue }
                fingers[sample.id]?.location = point
                fingers[sample.id]?.ended = now
                let id = sample.id
                Task { [weak self] in
                    try? await Task.sleep(for: .seconds(Self.fade))
                    if self?.fingers[id]?.ended != nil { self?.fingers[id] = nil }
                }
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
