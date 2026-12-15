// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: GPL-3.0-or-later

import SwiftUI
import UIKit

/// Tells which side of the screen an iPhone's camera housing is on while the phone lies on its side,
/// and again whenever that changes. `nil` upright, and on an iPad.
///
/// The safe area cannot say: it is the same on both sides, and does not change when the phone is
/// turned from one side to the other.
struct HousingEdgeProbe: UIViewRepresentable {
    var onChange: (HorizontalEdge?) -> Void

    func makeUIView(context: Context) -> Probe {
        let view = Probe()
        view.isUserInteractionEnabled = false
        return view
    }

    func updateUIView(_ view: Probe, context: Context) {
        view.onChange = onChange
    }

    final class Probe: UIView {
        var onChange: (HorizontalEdge?) -> Void = { _ in }
        private var observation: NSKeyValueObservation?
        private var last: HorizontalEdge?

        override func didMoveToWindow() {
            super.didMoveToWindow()
            observation = window?.windowScene?.observe(\.effectiveGeometry) { [weak self] _, _ in
                DispatchQueue.main.async { self?.report() }
            }
            // Not during layout: this changes observed state.
            DispatchQueue.main.async { [weak self] in self?.report() }
        }

        private func report() {
            guard let scene = window?.windowScene else { return }
            let edge = housingEdge(in: scene)
            guard edge != last else { return }
            last = edge
            onChange(edge)
        }

        private func housingEdge(in scene: UIWindowScene) -> HorizontalEdge? {
            guard traitCollection.userInterfaceIdiom == .phone else { return nil }
            let isRightToLeft = effectiveUserInterfaceLayoutDirection == .rightToLeft
            // The interface's orientation names the side the bottom of the phone is on.
            return switch scene.effectiveGeometry.interfaceOrientation {
            case .landscapeLeft: isRightToLeft ? .leading : .trailing
            case .landscapeRight: isRightToLeft ? .trailing : .leading
            default: nil
            }
        }
    }
}
