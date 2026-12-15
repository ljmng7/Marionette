// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: GPL-3.0-or-later

import SwiftUI
import MarionetteKit

/// How the device is folded, as far as layout is concerned.
///
/// This file and `SessionArrangement.swift` are the only places that use iPhone Duo API; everything
/// in them is behind `#available(iOS 27.1, *)`. The pose comes from the system's *division* reserved
/// region — where it says content should split — never from the hinge angle.
struct FoldContext: Hashable {
    enum Pose: Hashable {
        /// No active fold: closed, opened flat, or a device that does not fold.
        case flat
        /// An active fold running across the screen (laptop pose): the input deck gets the lower pane.
        case docked
        /// An active fold running down the screen (book pose, partly open): panes stay overlaid.
        case book
    }

    var pose: Pose = .flat
    /// The fold's frame in the arrangement's coordinate space, when there is one.
    var division: CGRect?
    /// True when a test argument, not the system, produced this context.
    var isSimulated = false

    /// Reads the fold from the system for a view's geometry.
    @MainActor
    static func resolve(_ proxy: GeometryProxy) -> FoldContext {
        if #available(iOS 27.1, *) {
            guard let fold = proxy.reservedRegions(kind: .division).first(where: \.isActive) else { return FoldContext() }
            return FoldContext(pose: fold.frame.width >= fold.frame.height ? .docked : .book, division: fold.frame)
        }
        return FoldContext()
    }

    /// Upright on a device without a fold, the laptop pose all the same: the picture at the top,
    /// as wide as the screen and as tall as its shape makes it, and the deck in all the rest below
    /// it. `size` is the container's, `insets` its safe area; the picture starts at the safe area's
    /// top. Before the desktop has a size, its shape is taken to be the window's on its side.
    static func upright(in size: CGSize, insets: EdgeInsets, pictureAspect: Double?) -> FoldContext {
        let width = size.width + insets.leading + insets.trailing
        let height = size.height + insets.top + insets.bottom
        let aspect = pictureAspect ?? height / max(width, 1)
        let picture = (width / max(aspect, 0.1)).rounded()
        let thickness = 1.0
        return FoldContext(pose: .docked, division: CGRect(x: 0, y: picture, width: size.width, height: thickness))
    }

    /// The window on its side, as the Mac's display is sized for it when upright.
    static func landscapePane(in size: CGSize, insets: EdgeInsets) -> CGSize {
        CGSize(width: size.height + insets.top + insets.bottom, height: size.width + insets.leading + insets.trailing)
    }

    /// ``landscapePane(in:insets:)`` when the session is, or will be once connected, upright with the deck
    /// below the picture; `nil` when it is not. The window's own shape decides: what an iPad's keyboard
    /// leaves of an upright one is wider than tall.
    @MainActor
    static func uprightPane(in proxy: GeometryProxy, docksUpright: Bool, override: FoldOverride?) -> CGSize? {
        guard docksUpright, override == nil, resolve(proxy).pose == .flat else { return nil }
        let window = landscapePane(in: proxy.size, insets: proxy.safeAreaInsets)
        return window.width > window.height ? window : nil
    }

    /// The context a `-MarionetteFoldOverride` argument stands for, in a container of the given size.
    static func simulated(_ override: FoldOverride, in size: CGSize) -> FoldContext {
        let thickness = 12.0
        switch override {
        case .docked:
            return FoldContext(pose: .docked, division: CGRect(x: 0, y: (size.height - thickness) / 2, width: size.width, height: thickness), isSimulated: true)
        case .book:
            return FoldContext(pose: .book, division: CGRect(x: (size.width - thickness) / 2, y: 0, width: thickness, height: size.height), isSimulated: true)
        }
    }
}

extension EnvironmentValues {
    @Entry var foldContext = FoldContext()
}

/// Tells its content which side the system stands its bars up along, when it does: on the outer
/// display of a closed iPhone Duo the title bar becomes a column on the trailing side. `nil`
/// everywhere bars are horizontal, and on systems without the notion.
struct VerticalBarEdgeReader<Content: View>: View {
    @ViewBuilder var content: (HorizontalEdge?) -> Content

    var body: some View {
        if #available(iOS 27.1, *) {
            Reader(content: content)
        } else {
            content(nil)
        }
    }

    @available(iOS 27.1, *)
    private struct Reader<Inner: View>: View {
        @Environment(\.toolbarVerticalEdge) private var edge
        @ViewBuilder var content: (HorizontalEdge?) -> Inner

        var body: some View { content(edge) }
    }
}
