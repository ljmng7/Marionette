// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: Apache-2.0

import Foundation
import RemoteDesktopCore
import RemoteDesktopInteraction
import Testing
@testable import MarionetteKit

/// The Mac keyboard on an iPhone held upright.
@MainActor
@Suite struct NarrowKeyboardTests {
    private static let size = ViewSize(width: 390, height: 540)

    private func layout(_ keyboard: MacKeyboardLayout) -> DeckLayout {
        DeckLayout(in: Self.size, keysAtBottom: true, bottomRowHeight: 54.5, keyboard: keyboard)
    }

    @Test func lettersAreWideEnoughToTypeAndBothLayersAreTheSameSize() throws {
        let plain = layout(.narrow), functions = layout(.narrowFunctionLayer)
        let a = try #require(plain.keyFrames.first { $0.key.id == "a" })
        #expect(a.frame.width > 30)
        // Their row is centred, with as much room at either end.
        let l = try #require(plain.keyFrames.first { $0.key.id == "l" })
        #expect(abs((a.frame.minX - plain.keys.minX) - (plain.keys.maxX - l.frame.maxX)) < 0.001)
        #expect(a.frame.minX > plain.keys.minX + 10)
        #expect(plain.keys == functions.keys)
        let full = DeckLayout(in: Self.size, keysAtBottom: true, bottomRowHeight: 54.5)
        #expect(full.keys == plain.keys)
    }

    @Test func fnIsTheMacsTappedOrHeldAndTwoTapsPutTheFunctionKeysUp() async throws {
        let fixture = try Fixture()
        var preferences = SessionPreferences(defaults: fixture.defaults)
        preferences.usesMacHelper = true
        preferences.save(to: fixture.defaults)
        let model = try await fixture.connectedModel()
        let session = fixture.backend.sessions[0]
        func key(_ id: String) throws -> MacKeyboardLayout.Key {
            try #require(MacKeyboardLayout.narrowFunctionLayer.key(withID: id))
        }
        func tap(_ id: String) throws {
            model.pressDeckKey(try key(id))
            model.releaseDeckKey(try key(id))
        }
        func sent() -> [KeyCode?] { session.receivedInput.compactMap(\.key).map(\.key) }

        // One tap is the Mac's, after the time a second one has to follow.
        try tap("function")
        #expect(sent().isEmpty)
        try await waitUntil { sent() == [.function, .function] }

        // Two put the function keys up, and the Mac hears of neither. Another puts them away.
        try tap("function")
        try tap("function")
        #expect(model.uiState.isDeckFunctionLayerOn)
        try tap("f3")
        try tap("f4")
        #expect(model.uiState.isDeckFunctionLayerOn)
        try tap("function")
        #expect(!model.uiState.isDeckFunctionLayerOn)
        try await Task.sleep(for: SessionModel.deckFunctionDoubleTap * 2)
        #expect(Array(sent().dropFirst(2)) == [.f3, .f3, .f4, .f4])

        // Held, it is down on the Mac for as long, alone or under another key.
        model.pressDeckKey(try key("function"))
        try await waitUntil { sent().count == 7 }
        #expect(!model.uiState.isDeckFunctionLayerOn)
        try tap("leftArrow")
        model.releaseDeckKey(try key("function"))
        #expect(Array(sent().dropFirst(6)) == [.function, .home, .home, .function])

        // A chord faster than the hold is one all the same, and a key after a tap comes after it.
        model.pressDeckKey(try key("function"))
        try tap("leftArrow")
        model.releaseDeckKey(try key("function"))
        #expect(Array(sent().dropFirst(10)) == [.function, .home, .home, .function])
        try tap("function")
        try tap("a")
        #expect(Array(sent().dropFirst(14)) == [.function, .function, .a, .a])

        // Interrupted, nothing stays down.
        model.pressDeckKey(try key("function"))
        try await waitUntil { sent().count == 19 }
        model.cancelGestures()
        model.releaseDeckKey(try key("function"))
        #expect(Array(sent().dropFirst(18)) == [.function, .function])
        model.disconnect()
    }

    /// Wherever a finger lands among the keys, it is on one: in a gap, the nearest, and at the ends of
    /// the short row the letter there.
    @Test func noPlaceAmongTheKeysIsDead() throws {
        let deck = layout(.narrow), keys = deck.keys
        var recognizer = DeckTouchRecognizer()
        recognizer.showsKeys = true
        recognizer.keys = keys
        recognizer.keyFrames = deck.keyFrames
        recognizer.keyUnit = deck.keyUnit
        func key(at point: ViewPoint) -> String? {
            defer { _ = recognizer.reset() }
            _ = recognizer.admit([TouchSample(id: 1, phase: .began, location: point, timestamp: 0)], tapSlop: 10, hitTested: false)
            return recognizer.pressedKeys.first
        }
        for x in stride(from: keys.minX + 0.5, to: keys.maxX, by: 3) {
            for y in stride(from: keys.minY + 0.5, to: keys.maxY, by: 3) {
                let point = ViewPoint(x: x, y: y)
                let hit = try #require(key(at: point), "\(point)")
                if let under = deck.keyFrames.first(where: { $0.frame.contains(point) }) { #expect(hit == under.key.id) }
            }
        }
        let a = try #require(deck.keyFrames.first { $0.key.id == "a" }).frame
        #expect(key(at: ViewPoint(x: keys.minX + 1, y: a.midY)) == "a")
        #expect(key(at: ViewPoint(x: keys.maxX - 1, y: a.midY)) == "l")
    }

    @Test func eachKeyIsFeltOnceAsTheFingerLands() async throws {
        let model = try await Fixture().connectedModel()
        var felt: [InteractionEffect.Feedback] = []
        model.onFeedback = { felt.append($0) }
        model.setUprightPane(ViewSize(width: 874, height: 402))
        model.setUprightKeyboard(.deckKeyboard)
        let deck = layout(.narrow)
        model.setDeckLayout(deck, showsKeys: true)
        func touch(_ finger: Int, _ id: String, _ phase: TouchSample.Phase, _ time: Double) throws {
            let frame = try #require(deck.keyFrames.first { $0.key.id == id }).frame
            model.handleTouches([TouchSample(id: finger, phase: phase, location: frame.center, timestamp: time)], on: .deck)
        }
        try touch(1, "a", .began, 1)
        #expect(felt == [.keyPress(.character)])
        // Rolled over onto the next, and the same key again.
        try touch(2, "s", .began, 1.05)
        #expect(felt.count == 2)
        try touch(1, "a", .ended, 1.1)
        try touch(2, "s", .ended, 1.15)
        #expect(felt.count == 2)
        try touch(1, "s", .began, 1.2)
        try touch(1, "s", .ended, 1.25)
        #expect(felt == Array(repeating: .keyPress(.character), count: 3))
        // The others each have a feel of their own.
        felt = []
        for (index, id) in ["leftCommand", "function", "space", "returnOrEnter", "deleteBackward", "tab"].enumerated() {
            try touch(1, id, .began, 2 + Double(index))
            try touch(1, id, .ended, 2.05 + Double(index))
        }
        #expect(felt == [.control, .control, .space, .space, .delete, .control].map { .keyPress($0) })
        model.disconnect()
    }

    /// fn⌃C and the like, however quickly the fingers follow each other, reach the Mac as they do from
    /// the full keyboard: fn before the rest.
    @Test(arguments: [MacKeyboardLayout.ansi, .narrow], [0, 300])
    func fnComesFirstInAChord(keyboard: MacKeyboardLayout, hold: Int) async throws {
        let fixture = try Fixture()
        var preferences = SessionPreferences(defaults: fixture.defaults)
        preferences.usesMacHelper = true
        preferences.save(to: fixture.defaults)
        let model = try await fixture.connectedModel()
        model.setUprightPane(ViewSize(width: 874, height: 402))
        model.setUprightKeyboard(.deckKeyboard)
        let deck = layout(keyboard)
        func touch(_ finger: Int, _ id: String, _ phase: TouchSample.Phase, _ time: Double) throws {
            let frame = try #require(deck.keyFrames.first { $0.key.id == id }).frame
            model.setDeckLayout(deck, showsKeys: true)
            model.handleTouches([TouchSample(id: finger, phase: phase, location: frame.center, timestamp: time)], on: .deck)
        }
        func sent() -> [KeyCode?] { fixture.backend.sessions[0].receivedInput.compactMap(\.key).map(\.key) }

        try touch(1, "function", .began, 1)
        try await Task.sleep(for: .milliseconds(hold))
        try touch(2, "leftControl", .began, 1.4)
        #expect(sent() == [.function], "fn is down as soon as another finger is")
        try touch(2, "leftControl", .ended, 1.45)
        try touch(3, "c", .began, 1.5)
        try touch(3, "c", .ended, 1.55)
        try touch(1, "function", .ended, 1.6)
        let c = try #require(keyboard.key(withID: "c")).key
        #expect(sent() == [.function, .leftControl, c, c, .leftControl, .function])
        #expect(!model.uiState.isDeckFunctionLayerOn)
        model.disconnect()
    }
}
