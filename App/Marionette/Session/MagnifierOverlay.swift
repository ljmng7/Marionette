// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: GPL-3.0-or-later

import RemoteDesktopInteraction
import SwiftUI
import MarionetteKit

/// On the magnified picture: in its top left corner a small picture of the whole display with the
/// part on screen marked, and in its top right corner the way out.
struct MagnifierOverlay: View {
    let session: SessionModel
    /// The stage's safe area: both keep out of the status bar and the camera housing.
    let insets: EdgeInsets

    @State private var preview: CGImage?

    private static let margin: CGFloat = 10

    var body: some View {
        GeometryReader { proxy in
            let viewport = session.uiState.viewport
            let takesCorner = ControlStrip.takesCorner(in: session, stageHeight: proxy.size.height)
            let isUnderStrip = takesCorner && !session.uiState.areControlsCollapsed
            // The picture's own corners, as far as they are on screen and clear of the strip.
            let left = max(viewport.contentFrame.minX, insets.leading)
            let right = min(viewport.contentFrame.maxX, proxy.size.width - insets.trailing - (takesCorner ? ControlStrip.buttonWidth : 0))
            HStack(alignment: .top) {
                map(viewport)
                Spacer(minLength: 0)
                exitButton
                    .padding(.top, isUnderStrip ? ControlStrip.buttonWidth : 0)
            }
            .padding(Self.margin)
            .frame(width: max(0, right - left))
            .offset(x: left, y: max(insets.top, viewport.contentFrame.minY))
            .animation(.snappy, value: isUnderStrip)
        }
        .environment(\.colorScheme, .dark)
        // The whole display as it is now, or nearly: often enough to find one's way by.
        .task {
            let renderer = session.renderer
            while !Task.isCancelled {
                let image = await Task.detached(priority: .utility) { renderer.snapshot(maximumPixelDimension: 360) }.value
                if let image { preview = image }
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }

    private var exitButton: some View {
        Button {
            session.setMagnifying(false)
        } label: {
            ControlStripGlyph(systemImage: "xmark")
        }
        .buttonStyle(.plain)
        .glassEffect(.regular.interactive(), in: .circle)
        .accessibilityLabel("Exit Magnifier")
        .accessibilityShowsLargeContentViewer { Label("Exit Magnifier", systemImage: "xmark") }
        .accessibilityIdentifier("exit-magnifier")
    }

    private func map(_ viewport: ViewportModel) -> some View {
        let content = viewport.contentSize
        let aspect = content.width > 0 && content.height > 0 ? Double(content.width) / Double(content.height) : 1.6
        // As wide as a thumb's reach allows on a phone, the same area whatever the display's shape.
        let width = (Double(120 * 75) * aspect).squareRoot()
        let size = CGSize(width: width, height: width / aspect)
        let part = viewport.visiblePart
        return ZStack(alignment: .topLeading) {
            if let preview {
                Image(decorative: preview, scale: 1).resizable()
            } else {
                Color.black
            }
            Color.black.opacity(0.35)
            Rectangle()
                .strokeBorder(.white, lineWidth: 1.5)
                .frame(width: max(4, part.width * size.width), height: max(4, part.height * size.height))
                .offset(x: part.x * size.width, y: part.y * size.height)
        }
        .frame(width: size.width, height: size.height)
        .overlay(alignment: .bottomTrailing) {
            Text(verbatim: "\(viewport.fitMagnification.formatted(.number.precision(.fractionLength(1))))×")
                .font(.system(size: 11, weight: .semibold).monospacedDigit())
                .padding(.horizontal, 4)
                .padding(.vertical, 1)
                .background(.black.opacity(0.6), in: .rect(cornerRadius: 3))
                .padding(3)
        }
        .clipShape(.rect(cornerRadius: MacKeyboardView.cornerRadius))
        .overlay { RoundedRectangle(cornerRadius: MacKeyboardView.cornerRadius).strokeBorder(.white.opacity(0.35), lineWidth: 0.5) }
        .shadow(color: .black.opacity(0.4), radius: 6, y: 2)
        // A drag that starts here moves the picture like any other.
        .allowsHitTesting(false)
        .accessibilityElement()
        .accessibilityLabel("Magnifier")
        .accessibilityValue(Text(verbatim: "\(viewport.fitMagnification.formatted(.number.precision(.fractionLength(1))))×"))
        .accessibilityIdentifier("magnifier-map")
    }
}
