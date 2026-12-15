// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: Apache-2.0

import Foundation
import RemoteDesktopCore
import RemoteDesktopInteraction
import Testing
@testable import MarionetteKit

/// The magnifier: the picture enlarged to look at, with nothing on it reaching the remote machine.
@MainActor
@Suite struct MagnifierTests {
    private func magnifying(_ fixture: Fixture) async throws -> SessionModel {
        let model = try await fixture.connectedModel()
        model.stageLayoutChanged(size: CGSize(width: 1180, height: 820), safeArea: .zero, deviceScale: 2)
        try await waitUntil { model.hasFirstFrame }
        model.setMagnifying(true)
        return model
    }

    private func touch(_ model: SessionModel, _ id: Int, _ phase: TouchSample.Phase, _ x: Double, _ y: Double, _ time: Double) {
        model.handleTouches([TouchSample(id: id, phase: phase, location: ViewPoint(x: x, y: y), timestamp: time)], on: .stage)
    }

    @Test func itDoublesThePictureAndPutsItBack() async throws {
        let model = try await fixtureModel()
        let before = model.uiState.viewport
        model.setMagnifying(true)
        #expect(abs(model.uiState.viewport.fitMagnification - 2) < 0.001)
        let part = model.uiState.viewport.visiblePart
        #expect(abs(part.width - 0.5) < 0.01 && abs(part.x - 0.25) < 0.01)
        model.setMagnifying(false)
        #expect(model.uiState.viewport == before)
        model.disconnect()
    }

    private func fixtureModel() async throws -> SessionModel {
        let model = try await Fixture().connectedModel()
        model.stageLayoutChanged(size: CGSize(width: 1180, height: 820), safeArea: .zero, deviceScale: 2)
        try await waitUntil { model.hasFirstFrame }
        return model
    }

    @Test func nothingOnThePictureReachesTheRemoteMachine() async throws {
        let fixture = try Fixture()
        let model = try await magnifying(fixture)
        let sent = fixture.backend.sessions[0].receivedInput.count
        let center = ViewPoint(x: 590, y: 410)
        // A tap, a long press, a mouse, a wheel and a Pencil.
        touch(model, 1, .began, 590, 410, 1)
        touch(model, 1, .ended, 590, 410, 1.05)
        touch(model, 2, .began, 590, 410, 2)
        touch(model, 2, .ended, 590, 410, 3.5)
        model.pointerMoved(to: center)
        model.pointerButtons(.primary, at: center)
        model.pointerButtons([], at: center)
        model.pointerScrolled(by: ViewVector(dx: 0, dy: -30), at: center, phase: .began)
        model.pencil(TouchSample(id: 0, phase: .began, location: center, timestamp: 4))
        model.pencil(TouchSample(id: 0, phase: .ended, location: center, timestamp: 4.1))
        try await Task.sleep(for: .milliseconds(50))
        #expect(fixture.backend.sessions[0].receivedInput.count == sent)

        // Off again, a tap is a click.
        model.setMagnifying(false)
        touch(model, 3, .began, 590, 410, 5)
        touch(model, 3, .ended, 590, 410, 5.05)
        try await waitUntil { fixture.backend.sessions[0].receivedInput.count > sent }
        model.disconnect()
    }

    @Test func aFingerMovesThePictureAndTwoChangeItsSize() async throws {
        let model = try await magnifying(try Fixture())
        let start = model.uiState.viewport
        touch(model, 1, .began, 600, 400, 1)
        touch(model, 1, .moved, 560, 380, 1.1)
        #expect(abs(model.uiState.viewport.origin.x - (start.origin.x - 40)) < 0.001)
        #expect(abs(model.uiState.viewport.origin.y - (start.origin.y - 20)) < 0.001)
        // A second finger landing moves nothing; spread to twice as far apart, it doubles.
        touch(model, 2, .began, 660, 380, 1.2)
        #expect(model.uiState.viewport.scale == start.scale)
        touch(model, 2, .moved, 760, 380, 1.3)
        #expect(abs(model.uiState.viewport.fitMagnification - 4) < 0.001)
        // Pinched together it stops at the fitted size, and is still the magnifier.
        touch(model, 2, .moved, 580, 380, 1.4)
        touch(model, 2, .moved, 760, 380, 1.5)
        for _ in 0..<8 {
            touch(model, 2, .moved, 600, 380, 1.6)
            touch(model, 2, .ended, 600, 380, 1.6)
            touch(model, 2, .began, 760, 380, 1.6)
        }
        #expect(abs(model.uiState.viewport.fitMagnification - 1) < 0.001)
        #expect(model.uiState.isMagnifying)
        model.disconnect()
    }

    @Test func choosingAZoomEndsIt() async throws {
        let model = try await magnifying(try Fixture())
        model.setScaleToFit(true)
        #expect(!model.uiState.isMagnifying)
        #expect(model.uiState.zoomMode == .fit)
        model.setMagnifying(true)
        model.setUprightPane(ViewSize(width: 1180, height: 820))
        #expect(!model.uiState.isMagnifying)
        #expect(model.uiState.zoomMode == .fit)
        model.disconnect()
    }
}
