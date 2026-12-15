// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: Apache-2.0

import Foundation
import RemoteDesktopCore
import RemoteDesktopInteraction
import Testing
@testable import MarionetteKit

/// The desktop's place on the screen: the same in either input mode, and never under the keyboard.
@MainActor
@Suite struct LaptopStyleLayoutTests {
    @Test func bothInputModesShowTheDesktopInTheSamePlace() async throws {
        let fixture = try Fixture()
        let model = try await fixture.connectedModel()
        model.setInputMode(.touch)
        model.stageLayoutChanged(size: CGSize(width: 402, height: 874), safeArea: .zero, deviceScale: 3)
        model.setStageTopClearance(116)
        // 2560 × 1600 shown 402 points wide is 251.25 points tall.
        #expect(model.uiState.viewport.contentFrame.minY == (874 - 251.25) / 2)

        model.setInputMode(.trackpad)
        #expect(model.uiState.viewport.contentFrame.minY == (874 - 251.25) / 2)
        model.disconnect()
    }

    @Test func withTheKeyboardUpTheDesktopSitsAtTheTopInTouchModeToo() async throws {
        let fixture = try Fixture()
        let model = try await fixture.connectedModel()
        model.setInputMode(.touch)
        model.stageLayoutChanged(size: CGSize(width: 402, height: 874), safeArea: .zero, deviceScale: 3)
        model.setStageTopClearance(116)
        model.setKeyboardOverlap(400)
        #expect(model.uiState.viewport.contentFrame.minY == 116)
        #expect(model.uiState.viewport.contentFrame.width == 402)
        model.setKeyboardOverlap(0)
        #expect(model.uiState.viewport.contentFrame.minY == (874 - 251.25) / 2)
        model.disconnect()
    }

    @Test func theKeyboardMakesAFittedDesktopSmallerRatherThanCoverIt() async throws {
        let fixture = try Fixture()
        let model = try await fixture.connectedModel()
        model.setInputMode(.touch)
        model.stageLayoutChanged(size: CGSize(width: 1180, height: 820), safeArea: .zero, deviceScale: 2)
        #expect(model.uiState.viewport.contentFrame.width == 1180)

        model.setKeyboardOverlap(300)
        let frame = model.uiState.viewport.contentFrame
        #expect(model.uiState.viewport.mode == .fit)
        #expect(abs(frame.height - (820 - 300)) < 0.001)
        #expect(frame.maxY <= 820 - 300 + 0.001)

        model.setKeyboardOverlap(0)
        #expect(model.uiState.viewport.contentFrame.width == 1180)
        model.disconnect()
    }
}
