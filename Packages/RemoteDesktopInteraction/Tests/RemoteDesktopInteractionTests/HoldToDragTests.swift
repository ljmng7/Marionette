// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: Apache-2.0

import RemoteDesktopCore
import RemoteDesktopInteraction
import Testing

/// The remote picture as a trackpad, with a held finger holding the button and three-finger swipes.
private func holdingTrackpad() -> TrackpadInterpreter {
    var configuration = GestureConfiguration()
    configuration.pointerAcceleration = false
    configuration.holdPressesButton = true
    configuration.threeFingerSwipes = true
    return TrackpadInterpreter(configuration: configuration, zoomAnchor: .touchCentroid)
}

@Suite struct HoldToDragTests {
    @Test func aHeldFingerPressesTheButtonAndLiftingClicks() {
        var rig = Rig(holdingTrackpad())
        rig.down(100, 100, at: 0)
        let held = rig.advance(to: 0.45)
        #expect(held.pointers == [pointer(400, 300, .primary)])
        #expect(held.feedback == [.dragBegan])
        #expect(rig.context.buttons == .primary)
        let lifted = rig.up(101, 100, at: 0.7)
        #expect(lifted.pointers == [pointer(400, 300)])
        #expect(lifted.feedback == [.dragEnded])
        #expect(rig.context.buttons.isEmpty)
        #expect(rig.interpreter.isIdle)
    }

    @Test func aHeldFingerThatMovesDrags() {
        var rig = Rig(holdingTrackpad())
        rig.down(100, 100, at: 0)
        rig.advance(to: 0.5)
        #expect(rig.move(110, 100, at: 0.6).pointers == [pointer(420, 300, .primary)])
        #expect(rig.up(110, 100, at: 0.7).pointers == [pointer(420, 300)])
        #expect(rig.log.feedback == [.dragBegan, .dragEnded])
        #expect(rig.log.feedback.contains(.secondaryClick) == false)
    }

    @Test func aQuickTapStillClicksAndTwoFingersStillRightClick() {
        var rig = Rig(holdingTrackpad())
        rig.down(100, 100, at: 0)
        #expect(rig.up(100, 100, at: 0.1).pointers == [pointer(400, 300), pointer(400, 300, .primary), pointer(400, 300)])
        rig.down(0, 100, 150, at: 1)
        rig.down(1, 140, 150, at: 1.01)
        rig.up(0, 100, 150, at: 1.1)
        let tap = rig.up(1, 140, 150, at: 1.12)
        #expect(tap.feedback == [.secondaryClick])
    }

    @Test func threeFingerSwipeUpShowsMissionControlButAPinchStillZoomsTheView() {
        var rig = Rig(holdingTrackpad())
        rig.down(0, 100, 150, at: 0)
        rig.down(1, 140, 150, at: 0.01)
        rig.down(2, 180, 150, at: 0.02)
        rig.send((0...2).map { sample($0, .moved, 100 + Double($0) * 40, 90, 0.1) })
        rig.send((0...2).map { sample($0, .ended, 100 + Double($0) * 40, 90, 0.2) })
        let keys = rig.log.inputs.compactMap { if case .key(let event) = $0 { event.key } else { nil } }
        #expect(keys == [.leftControl, .upArrow, .upArrow, .leftControl])
        #expect(rig.interpreter.isIdle)

        var pinch = Rig(holdingTrackpad())
        pinch.down(0, 100, 150, at: 0)
        pinch.down(1, 200, 150, at: 0.01)
        pinch.send([sample(0, .moved, 80, 150, 0.05), sample(1, .moved, 220, 150, 0.05)])
        #expect(pinch.log.changesViewport)
    }

    @Test func aThreeFingerTapDoesNothingWithoutForwarding() {
        var rig = Rig(holdingTrackpad())
        rig.down(0, 100, 150, at: 0)
        rig.down(1, 140, 150, at: 0.01)
        rig.down(2, 180, 150, at: 0.02)
        rig.send((0...2).map { sample($0, .ended, 100 + Double($0) * 40, 150, 0.1) })
        #expect(rig.log.inputs.isEmpty)
    }
}
