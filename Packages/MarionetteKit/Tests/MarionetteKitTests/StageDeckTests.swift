// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: Apache-2.0

import Foundation
import RemoteDesktopCore
import RemoteDesktopInteraction
import Testing
@testable import MarionetteKit

private let iPhone = ViewSize(width: 874, height: 402)
private let iPad = ViewSize(width: 1210, height: 834)

/// The picture as it is fitted above the deck: 16:10, in the middle of the top edge.
private func picture(on stage: ViewSize) -> ViewRect {
    let height = stage.height - DeckLayout.overlap(inStageOfHeight: stage.height)
    let width = min(stage.width, height * 1.6)
    return ViewRect(x: (stage.width - width) / 2, y: 0, width: width, height: width / 1.6)
}

private func layout(_ stage: ViewSize, _ placement: KeyboardPlacement, housing: ViewInsets = .zero) -> DeckLayout {
    .overStage(stage, picture: picture(on: stage), placement: placement, showsKeys: true, housing: housing)
}

private func intersects(_ a: ViewRect, _ b: ViewRect) -> Bool {
    a.minX < b.maxX && b.minX < a.maxX && a.minY < b.maxY && b.minY < a.maxY
}

/// Every rectangle can be reached from the first through ones that overlap.
private func isInOnePiece(_ rects: [ViewRect]) -> Bool {
    var reached = [rects[0]], rest = Array(rects.dropFirst())
    while let next = rest.firstIndex(where: { rect in reached.contains { intersects($0, rect) } }) {
        reached.append(rest.remove(at: next))
    }
    return rest.isEmpty
}

/// The deck over the remote display: the Mac keyboard on the bottom edge and trackpad in all the rest.
@Suite struct StageDeckLayoutTests {
    @Test(arguments: [iPhone, iPad], KeyboardPlacement.allCases)
    func theTrackpadIsWhateverTheKeysAndThePictureLeave(stage: ViewSize, placement: KeyboardPlacement) {
        let deck = layout(stage, placement)
        #expect(deck.keys.maxY == stage.height - DeckLayout.margin)
        let shown = picture(on: stage)
        for region in deck.trackpadRegions {
            #expect(!intersects(region, deck.keys))
            #expect(!intersects(region, shown))
            #expect(region.minX >= 0 && region.maxX <= stage.width && region.minY >= 0 && region.maxY <= stage.height)
        }
        // Anywhere well inside the stage is one of the three.
        for x in stride(from: 30.0, to: stage.width - 30, by: 25) {
            for y in stride(from: 30.0, to: stage.height - 30, by: 25) {
                let point = ViewPoint(x: x, y: y)
                let near = [deck.keys, shown].contains {
                    ViewRect(x: $0.x - 30, y: $0.y - 30, width: $0.width + 60, height: $0.height + 60).contains(point)
                }
                #expect(near || deck.trackpadRegions.contains { $0.contains(point) }, "\(point)")
            }
        }
    }

    @Test(arguments: [iPhone, iPad], KeyboardPlacement.allCases)
    func theGrownTrackpadIsInOnePiece(stage: ViewSize, placement: KeyboardPlacement) {
        let deck = layout(stage, placement), shown = picture(on: stage)
        let grown = deck.grownTrackpadRegions
        #expect(isInOnePiece(grown))
        for region in grown {
            #expect(!intersects(region, shown))
            #expect(region.minX >= DeckLayout.margin && region.maxX <= stage.width - DeckLayout.margin)
        }
    }

    @Test func uprightTheGrownTrackpadIsInOnePiece() {
        let deck = DeckLayout(in: ViewSize(width: 390, height: 520), keysAtBottom: true)
        #expect(!isInOnePiece(deck.trackpadRegions + [deck.keys]))
        #expect(isInOnePiece(deck.grownTrackpadRegions))
    }

    @Test func theKeysGoToTheirSide() {
        let left = layout(iPhone, .left), right = layout(iPhone, .right), full = layout(iPhone, .full)
        #expect(left.keys.minX == DeckLayout.margin)
        #expect(right.keys.maxX == iPhone.width - DeckLayout.margin)
        #expect(left.keys.width == right.keys.width)
        #expect(full.keys.width == iPhone.width - 2 * DeckLayout.margin)
        #expect(left.keys.size.height == full.keys.size.height)
    }

    @Test func onlyTheKeysKeepClearOfTheCameraHousing() {
        let deck = layout(iPhone, .right, housing: ViewInsets(right: 62))
        #expect(deck.keys.maxX == iPhone.width - 62)
        #expect(deck.trackpadRegions.contains { $0.maxX == iPhone.width - DeckLayout.margin && $0.maxY == iPhone.height - DeckLayout.margin })
    }

    @Test(arguments: [iPhone, iPad], KeyboardPlacement.allCases)
    func nothingComesBetweenThePictureAndTheKeys(stage: ViewSize, placement: KeyboardPlacement) {
        let deck = layout(stage, placement), shown = picture(on: stage)
        #expect(abs(deck.keys.minY - DeckLayout.keySpacing - shown.maxY) < 0.001)
        let between = ViewRect(x: shown.x, y: shown.maxY - 1, width: shown.width, height: DeckLayout.keySpacing + 2)
        #expect(!deck.trackpadRegions.contains { intersects($0, between) && $0.minX < shown.midX && $0.maxX > shown.midX })
    }

    @Test func thePictureKeepsRoomAboveTheKeys() {
        for stage in [iPhone, iPad] {
            #expect(picture(on: stage).height > stage.height / 3)
            #expect(layout(stage, .full).keys.minY >= stage.height - DeckLayout.overlap(inStageOfHeight: stage.height))
        }
    }

    /// Over the system keyboard, what the picture leaves is trackpad, and the picture is not.
    @Test func theRoomBesideThePictureIsTrackpadOverTheSystemKeyboard() throws {
        let shown = ViewRect(x: 300, y: 0, width: 270, height: 169)
        let deck = try #require(DeckLayout.aroundPicture(shown, in: iPhone, bottom: 168))
        #expect(deck.trackpadRegions.count == 2)
        #expect(deck.picture == shown)
        for region in deck.trackpadRegions {
            #expect(!intersects(region, shown))
            #expect(region.minY == DeckLayout.margin && region.maxY == 168)
        }
        // A picture that leaves nothing has none.
        #expect(DeckLayout.aroundPicture(ViewRect(x: -20, y: -20, width: 2000, height: 1200), in: iPad, bottom: 500) == nil)
    }
}

@MainActor
@Suite struct StageDeckSessionTests {
    @Test func touchesOnThePictureAreNotTheDecks() async throws {
        let fixture = try Fixture()
        let model = try await fixture.connectedModel()
        model.showMacKeyboard(at: .left)
        let deck = layout(iPhone, .left)
        model.setDeckLayout(deck, showsKeys: true)
        #expect(!model.deckTrackpadClaims(picture(on: iPhone).center))
        #expect(model.deckTrackpadClaims(ViewPoint(x: 20, y: 100)))
        model.disconnect()
    }

    @Test func thePictureMovesThereWithTheKeyboard() async throws {
        let fixture = try Fixture()
        let model = try await fixture.connectedModel()
        model.stageLayoutChanged(size: CGSize(width: 874, height: 402), safeArea: .zero, deviceScale: 3)
        try await waitUntil { model.hasFirstFrame }
        let before = model.uiState.viewport.contentFrame
        // Nothing to step it: it is there at once.
        model.setKeyboardOverlap(200)
        #expect(model.uiState.pictureMotion == nil)
        model.setKeyboardOverlap(0)

        model.setMovesPicture(true)
        model.setKeyboardOverlap(200)
        let after = model.uiState.viewport.contentFrame
        #expect(after.width < before.width)
        #expect(model.uiState.shownPicture == before)
        var widths: [Double] = []
        for step in 0..<20 {
            model.stepPicture(at: 10 + Double(step) / 60)
            widths.append(model.uiState.shownPicture.width)
        }
        #expect(widths == widths.sorted(by: >))
        #expect(widths.allSatisfy { $0 <= before.width && $0 >= after.width })
        // Turned back on the way, it goes back from where it is.
        let reached = model.uiState.shownPicture
        model.setKeyboardOverlap(0)
        #expect(model.uiState.shownPicture == reached)
        model.stepPicture(at: 11)
        model.stepPicture(at: 12)
        #expect(model.uiState.pictureMotion == nil)
        #expect(model.uiState.shownPicture == before)
        model.disconnect()
    }

    @Test func thePlaceIsRememberedWithTheKeyboard() throws {
        let fixture = try Fixture()
        let model = fixture.makeModel()
        #expect(model.uiState.keyboardPlacement == .full)
        model.showMacKeyboard(at: .right)
        #expect(model.uiState.deckSurface == .keyboard)
        let next = fixture.makeModel()
        #expect(next.uiState.keyboardPlacement == .right)
        next.toggleInputPanel()
        #expect(next.uiState.inputPanel == .deckKeyboard)
    }

    @Test func uprightTheControlGoesBetweenTheTwoKeyboards() throws {
        let fixture = try Fixture()
        let model = fixture.makeModel()
        model.setUprightPane(ViewSize(width: 1210, height: 834))
        #expect(model.uiState.deckSurface == .keyboard)
        model.toggleInputPanel()
        #expect(model.uiState.isKeyboardRequested)
        #expect(model.uiState.deckSurface == .trackpad)
        // On its side the session is as it was: the choice is the upright one's alone.
        model.setUprightPane(nil)
        #expect(model.uiState.inputPanel == .hidden)
        #expect(!model.uiState.isKeyboardRequested)
        let next = fixture.makeModel()
        #expect(next.uiState.uprightKeyboard == .systemKeyboard)
        next.setUprightPane(ViewSize(width: 1210, height: 834))
        next.toggleInputPanel()
        #expect(next.uiState.deckSurface == .keyboard)
    }

    @Test func aPhoneHasTheSystemKeyboardUprightUntilOneIsChosen() throws {
        let model = try Fixture().makeModel()
        model.uiState.isPhone = true
        #expect(model.uiState.uprightKeyboard == .systemKeyboard)
        model.setUprightKeyboard(.deckKeyboard)
        #expect(model.uiState.uprightKeyboard == .deckKeyboard)
    }

    @Test func theSystemKeyboardMakesWayForAFingerThatReachesIt() async throws {
        let fixture = try Fixture()
        let model = try await fixture.connectedModel()
        model.setUprightPane(ViewSize(width: 874, height: 402))
        model.setUprightKeyboard(.systemKeyboard)
        let deck = DeckLayout(in: ViewSize(width: 390, height: 190))
        func touch(_ phase: TouchSample.Phase, _ y: Double, _ time: Double, height: Double = 190) {
            model.setDeckLayout(deck, showsKeys: false, height: height)
            model.handleTouches([TouchSample(id: 1, phase: phase, location: ViewPoint(x: 200, y: y), timestamp: time)], on: .deck)
        }
        // Within the trackpad nothing changes, however near the edge.
        touch(.began, 150, 0)
        touch(.moved, 185, 0.1)
        #expect(model.uiState.isKeyboardRequested)
        touch(.moved, 195, 0.2)
        #expect(!model.uiState.isKeyboardRequested)
        // The trackpad is taller now; the finger goes on over it and up again.
        touch(.moved, 320, 0.3, height: 520)
        touch(.ended, 320, 0.4, height: 520)
        #expect(!model.uiState.isKeyboardRequested)
        // Another stroke in the meantime keeps the room.
        touch(.began, 300, 0.6, height: 520)
        try await Task.sleep(for: SessionModel.keyboardReturnDelay * 1.5)
        #expect(!model.uiState.isKeyboardRequested)
        touch(.ended, 300, 2, height: 520)
        try await waitUntil { model.uiState.isKeyboardRequested }

        // What ends the gesture brings it back at once.
        touch(.began, 150, 3)
        touch(.moved, 200, 3.1)
        #expect(!model.uiState.isKeyboardRequested)
        model.setUprightKeyboard(.deckKeyboard)
        #expect(!model.uiState.isSystemKeyboardAside)
        model.disconnect()
    }

    /// Switching between the keyboards, the trackpad is sized for the one that is coming.
    @Test func theSystemKeyboardsHeightIsKeptWhileItIsAway() throws {
        let fixture = try Fixture()
        let model = fixture.makeModel()
        model.setUprightKeyboardHeight(300)
        #expect(model.uiState.uprightKeyboardHeight == nil, "on its side there is no deck above it")
        model.setUprightPane(ViewSize(width: 874, height: 402))
        model.setUprightKeyboard(.systemKeyboard)
        model.setUprightKeyboardHeight(350)
        model.setUprightKeyboard(.deckKeyboard)
        // What it reports as it leaves is not where it stands.
        model.setUprightKeyboardHeight(40)
        #expect(model.uiState.uprightKeyboardHeight == 350)
        #expect(fixture.makeModel().uiState.uprightKeyboardHeight == 350)
    }

    /// Upright the Mac keyboard's height is its own, for the width it has: an iPhone's keys taller than
    /// wide, an iPad's about square.
    @Test func uprightTheKeysAreAsTallAsTheirWidthAsksFor() throws {
        #expect(DeckLayout.uprightRowHeight(inWidth: 390) == DeckLayout.narrowRowHeight)
        for width in [732.0, 808, 822] {
            let row = DeckLayout.uprightRowHeight(inWidth: width)
            let deck = DeckLayout(in: ViewSize(width: width, height: 700), keysAtBottom: true, bottomRowHeight: row, keyboard: .ansi)
            let a = try #require(deck.keyFrames.first { $0.key.id == "a" }).frame
            #expect(abs(a.width - a.height) < 2)
            #expect(deck.keys.maxY == 700)
        }
        // Not flat in a slim window, nor all over the largest screen.
        #expect(DeckLayout.uprightRowHeight(inWidth: 550) == 48)
        #expect(DeckLayout.uprightRowHeight(inWidth: 1020) == 60)
    }

    /// The trackpad alone was once a choice; a session left on it starts with nothing shown.
    @Test func aRememberedTrackpadIsNotBroughtBack() throws {
        let fixture = try Fixture()
        fixture.defaults.set("trackpad", forKey: "session.inputPanel")
        fixture.defaults.set("trackpad", forKey: "input.defaultPanel")
        let preferences = SessionPreferences(defaults: fixture.defaults)
        #expect(preferences.inputPanel == .hidden)
        #expect(preferences.defaultInputPanel == .systemKeyboard)
    }
}
