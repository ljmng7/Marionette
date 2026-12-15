// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: GPL-3.0-or-later

import RemoteDesktopInteraction
import UIKit

/// Haptics for gesture milestones (click, long-press, drag start) and for on-screen keys.
///
/// Trackpad feedback mimics a Mac trackpad: a crisp tick when the button goes down (click,
/// secondary click, drag start) and a lighter one when it comes up at the end of a drag.
///
/// iOS does not offer apps the system keyboard's own haptics. Keys are told apart in the same spirit:
/// light under letters, fuller under the space bar, crisp under delete, soft under the rest.
@MainActor
final class GestureHaptics {
    private let press = UIImpactFeedbackGenerator(style: .rigid)
    private let impact = UIImpactFeedbackGenerator(style: .medium)
    private let character = UIImpactFeedbackGenerator(style: .light)
    private let space = UIImpactFeedbackGenerator(style: .medium)
    private let delete = UIImpactFeedbackGenerator(style: .rigid)
    private let control = UIImpactFeedbackGenerator(style: .soft)

    func play(_ feedback: InteractionEffect.Feedback) {
        switch feedback {
        case .click, .secondaryClick, .dragBegan: press.impactOccurred(intensity: 0.9)
        case .dragEnded: press.impactOccurred(intensity: 0.5)
        case .longPress: impact.impactOccurred()
        case .keyPress(let feel):
            switch feel {
            case .character: character.impactOccurred(intensity: 0.7)
            case .space: space.impactOccurred(intensity: 0.7)
            case .delete: delete.impactOccurred(intensity: 0.7)
            case .control: control.impactOccurred(intensity: 0.8)
            }
            // The next key is soon to follow, most often a letter, and must not be felt late.
            character.prepare()
        }
    }
}
