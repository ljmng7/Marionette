// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: Apache-2.0

import RemoteDesktopInteraction

/// Decides, for every finger on the input deck while the Mac keyboard is up, whether it is typing
/// or using the trackpad, and when the trackpad has grown over the keys.
///
/// A finger that starts beside the keys (``DeckLayout/trackpadRegions``) is the trackpad's. One that
/// starts among them is on the nearest key, gaps included, and sends nothing until its intent is
/// plain, as the system keyboard sends a letter only when it lifts:
///
/// - Lifted before anything else happened, it was a tap: the key goes down and up.
/// - Still down when the next key is touched, it was a tap too, and the key is sent then, as in fast
///   typing. Not if both landed at once (``rolloverDelay``): those may be about to move together. A
///   finger whose key was sent can still become the trackpad's with another.
/// - Held still for ``holdDelay``, it is holding the key, which goes down then and stays down until
///   it lifts. It is a key from then on, whatever it does.
/// - Slid further than a key is wide within ``holdDelay``, or moving at the same time as another
///   finger on the keys, it was never typing: typing does not slide, and fingers that type do not
///   move together. The trackpad grows over the keys and takes it, and every finger that lands until
///   the last one lifts. A key already held stays held, so holding Space while dragging works.
/// - Moved, but neither of those: it is not holding the key, and a tap does not last that long. It
///   becomes the trackpad's once it has slid ``minimumSlide``; lifted before then, it sends nothing.
///
/// Keys go down in the order they were touched: a key is sent only after every key touched before
/// it, which keeps fast, overlapping typing in order and a held modifier ahead of its letter. A
/// modifier latches when tapped, so it is never held and never counted as moving with another
/// finger. fn and Caps Lock are the exceptions: they go down as their finger lands and up as it
/// lifts, since what they do depends on how long they are held.
///
/// Points are in the coordinates of the deck's surface, as ``DeckLayout`` gives them; times are the
/// touches' timestamps.
struct DeckTouchRecognizer: Sendable, Hashable {
    /// The parts of the surface that are trackpad while the keys are up.
    var regions: [ViewRect] = []
    /// The remote picture under the deck, whose touches are its own whatever the deck shows.
    var picture: ViewRect?
    /// Where the keys are, gaps between them included.
    var keys = ViewRect.zero
    var keyFrames: [DeckLayout.KeyFrame] = []
    /// The width of a key one unit wide, in points.
    var keyUnit = 0.0
    /// The deck shows the Mac keyboard. Otherwise it shows the trackpad alone, and all of it is
    /// trackpad; so it is until the deck has said otherwise.
    var showsKeys = false
    /// The keys can be used. While they cannot, touches on them are left to the keys, which are
    /// drawn disabled.
    var acceptsKeys = true
    /// How far the trackpad has grown over the keys, from 0 (not at all) to 1 (it has them).
    private(set) var growth = 0.0
    /// The keys under a finger, to be drawn pressed: held, or waiting to see what the finger does.
    private(set) var pressedKeys: Set<String> = []

    enum Effect: Sendable, Hashable {
        /// Touches for the trackpad's interpreter.
        case trackpad([TouchSample])
        case keyDown(MacKeyboardLayout.Key)
        case keyUp(MacKeyboardLayout.Key)
        /// A modifier key was tapped, which latches it.
        case modifierTapped(MacKeyboardLayout.Key)
    }

    private enum Role: Sendable, Hashable {
        case trackpad
        /// On a key, or on none that can be used (`nil`), and not yet known to be typing.
        case pending(MacKeyboardLayout.Key?)
        case held(MacKeyboardLayout.Key)
        /// A modifier whose tap was sent because a key touched after it was.
        case tappedModifier(MacKeyboardLayout.Key)
        /// A key that was sent, down and up, because another tap followed it.
        case typed(MacKeyboardLayout.Key)
    }

    private struct Finger: Sendable, Hashable {
        var role: Role
        var start: ViewPoint
        var last: ViewPoint
        var lastRadius: Double
        var startTime: Double
        /// When it was put down, among the fingers that are down: keys go down in this order.
        var order: Int
        /// Has gone further than a tap may.
        var hasTravelled = false

        var isPendingModifier: Bool {
            if case .pending(let key?) = role { DeckTouchRecognizer.isModifier(key) } else { false }
        }

        var pressedKey: MacKeyboardLayout.Key? {
            switch role {
            case .pending(let key?), .held(let key), .tappedModifier(let key), .typed(let key): key
            default: nil
            }
        }
    }

    private var fingers: [Int: Finger] = [:]
    private var nextOrder = 0
    private var hasGrown = false
    /// The trackpad had grown when the deck's view last claimed a touch. UIKit asks before it
    /// delivers, and the last finger of a grown trackpad can lift in between: the touch it claimed
    /// is still the trackpad's.
    private var claimedWhileGrown = false

    /// How long a finger stays still on a key before the key is held, in seconds: longer than a
    /// typing tap lasts. The key then starts repeating ``KeyboardState/repeatDelay`` later.
    static let holdDelay = 0.3
    /// How long a finger is on a key before another that lands means the first was typing, in seconds.
    /// Two fingers put down to scroll are closer together than this, and two keys in a row are not.
    static let rolloverDelay = 0.05
    /// The least distance, in points, a finger slides from a key to be using the trackpad: about a
    /// key's width within ``holdDelay``, this much at any time after.
    static let minimumSlide = 28.0
    /// The distance from the keys at which they begin to give way to a finger approaching them
    /// from beside them, in points.
    static let approachDistance = 12.0

    var isTracking: Bool { !fingers.isEmpty }

    func pressedKey(for finger: Int) -> MacKeyboardLayout.Key? {
        fingers[finger]?.pressedKey
    }

    /// A trackpad finger has slid down to `edge`, where something under the deck stops the trackpad.
    func reaches(bottomEdge edge: Double) -> Bool {
        fingers.values.contains { $0.role == .trackpad && $0.hasTravelled && $0.last.y >= edge }
    }

    /// When ``advance(to:)`` has a key to hold, if a finger stays where it is.
    var nextDeadline: Double? {
        fingers.values.compactMap { finger -> Double? in
            guard case .pending(let key?) = finger.role, !Self.isModifier(key), !finger.hasTravelled else { return nil }
            return finger.startTime + Self.holdDelay
        }.min()
    }

    /// Whether a finger landing at `point` is the deck's to read: the trackpad's, or a key's, which
    /// it reads too so that a stroke begun on the keys can become the trackpad's.
    mutating func claims(_ point: ViewPoint) -> Bool {
        claimedWhileGrown = hasGrown
        guard picture?.contains(point) != true else { return false }
        return isTrackpad(point) || (acceptsKeys && keys.contains(point))
    }

    /// Takes one event's touches and returns what they come to.
    /// - Parameters:
    ///   - tapSlop: how far a finger may travel and still be a tap, in points.
    ///   - hitTested: the touches came to the deck's view because it claimed each one where it
    ///     landed. Such a finger is the deck's even if the claim has lapsed since.
    mutating func admit(_ samples: [TouchSample], tapSlop: Double, hitTested: Bool) -> [Effect] {
        var effects: [Effect] = []
        var trackpad: [TouchSample] = []
        var moved: Set<Int> = []
        var slid = false
        for sample in samples {
            switch sample.phase {
            case .began:
                let trackpadFinger = isTrackpad(sample.location) || (hitTested && claimedWhileGrown)
                guard trackpadFinger || (acceptsKeys && keys.contains(sample.location)) || hitTested else { continue }
                let role: Role = trackpadFinger ? .trackpad : .pending(acceptsKeys ? key(at: sample.location) : nil)
                fingers[sample.id] = Finger(role: role, start: sample.location, last: sample.location, lastRadius: sample.majorRadius, startTime: sample.timestamp, order: nextOrder)
                nextOrder += 1
                if role == .trackpad { trackpad.append(sample) }
                // fn and Caps Lock are held like a Mac keyboard's: down as the finger lands, up as it
                // lifts.
                if case .pending(let key?) = role, Self.isHeldOnTouch(key) {
                    effects += sendKeys(touchedBefore: nextOrder - 1)
                    fingers[sample.id]?.role = .held(key)
                    effects.append(.keyDown(key))
                } else if case .pending(.some) = role {
                    effects += typeKeys(touchedBefore: nextOrder - 1, at: sample.timestamp)
                }
            case .moved:
                guard var finger = fingers[sample.id] else { continue }
                finger.last = sample.location
                finger.lastRadius = sample.majorRadius
                if sample.location.distance(to: finger.start) > tapSlop { finger.hasTravelled = true }
                fingers[sample.id] = finger
                moved.insert(sample.id)
                switch finger.role {
                case .trackpad:
                    trackpad.append(sample)
                case .pending:
                    let distance = sample.location.distance(to: finger.start)
                    let quick = sample.timestamp - finger.startTime < Self.holdDelay
                    if distance > (quick ? max(Self.minimumSlide, keyUnit) : Self.minimumSlide) { slid = true }
                default:
                    break
                }
            case .ended, .cancelled:
                guard let finger = fingers.removeValue(forKey: sample.id) else { continue }
                switch finger.role {
                case .trackpad:
                    trackpad.append(sample)
                case .pending(let key?) where sample.phase == .ended:
                    if Self.isModifier(key) {
                        effects += sendKeys(touchedBefore: finger.order)
                        effects.append(.modifierTapped(key))
                    } else if !finger.hasTravelled || sample.timestamp - finger.startTime < Self.holdDelay {
                        effects += sendKeys(touchedBefore: finger.order, confirmedTapAt: sample.timestamp)
                        effects += [.keyDown(key), .keyUp(key)]
                    }
                case .held(let key):
                    effects.append(.keyUp(key))
                case .pending, .tappedModifier, .typed:
                    break
                }
            }
        }
        // Two fingers moving on the keys at once are not typing.
        let movingTogether = fingers.filter { id, finger in
            switch finger.role {
            case .pending where !finger.isPendingModifier, .typed: return finger.hasTravelled && moved.contains(id)
            default: return false
            }
        }
        let time = samples.map(\.timestamp).max() ?? 0
        if slid || movingTogether.count >= 2 || approachReachesKeys() {
            grow(at: time, into: &trackpad)
        }
        if fingers.isEmpty {
            hasGrown = false
            nextOrder = 0
        }
        updateAppearance()
        if !trackpad.isEmpty { effects.append(.trackpad(trackpad)) }
        return effects
    }

    /// Holds the keys whose fingers have stayed put for ``holdDelay`` by `time`.
    mutating func advance(to time: Double) -> [Effect] {
        let due = fingers.values.filter { finger in
            guard case .pending(let key?) = finger.role else { return false }
            return !Self.isModifier(key) && !finger.hasTravelled && finger.startTime + Self.holdDelay <= time
        }
        guard let latest = due.map(\.order).max() else { return [] }
        let effects = sendKeys(touchedBefore: latest + 1)
        updateAppearance()
        return effects
    }

    /// Forgets the fingers that are down: their gesture was abandoned, and what they do next is not
    /// the deck's. Returns the key-ups for the keys they held.
    mutating func reset() -> [Effect] {
        let held = fingers.values.sorted { $0.order < $1.order }.compactMap { finger -> Effect? in
            if case .held(let key) = finger.role { .keyUp(key) } else { nil }
        }
        fingers = [:]
        hasGrown = false
        nextOrder = 0
        updateAppearance()
        return held
    }

    // MARK: Deciding

    private func isTrackpad(_ point: ViewPoint) -> Bool {
        !showsKeys || hasGrown || regions.contains { $0.contains(point) }
    }

    /// The key a finger at `point` is meant for: in the row it is in or nearest to, the nearest key. The
    /// gaps are there to see, not to miss a key by, and so is the room at the ends of a short row.
    private func key(at point: ViewPoint) -> MacKeyboardLayout.Key? {
        guard keys.contains(point) else { return nil }
        func distances(_ frame: ViewRect) -> (Double, Double) {
            (max(frame.minY - point.y, 0, point.y - frame.maxY), max(frame.minX - point.x, 0, point.x - frame.maxX))
        }
        return keyFrames.min { distances($0.frame) < distances($1.frame) }?.key
    }

    fileprivate static func isModifier(_ key: MacKeyboardLayout.Key) -> Bool {
        if case .modifier = key.role { true } else { false }
    }

    /// Keys that go down as soon as they are touched.
    fileprivate static func isHeldOnTouch(_ key: MacKeyboardLayout.Key) -> Bool {
        key.key == .function || key.key == .capsLock
    }

    /// A finger that started beside the keys has travelled into them.
    private func approachReachesKeys() -> Bool {
        guard showsKeys, !hasGrown, !regions.isEmpty else { return false }
        return fingers.values.contains { $0.role == .trackpad && $0.hasTravelled && distance(from: $0.last, to: keys) <= 0 }
    }

    /// Sends keys that are still waiting ahead of `order`. If a later key was tapped, short
    /// overlapping presses are taps too, even when the earlier finger is still down.
    private mutating func sendKeys(touchedBefore order: Int, confirmedTapAt time: Double? = nil) -> [Effect] {
        var effects: [Effect] = []
        for (id, finger) in fingers.sorted(by: { $0.value.order < $1.value.order }) where finger.order < order {
            guard case .pending(let key?) = finger.role else { continue }
            if Self.isModifier(key) {
                fingers[id]?.role = .tappedModifier(key)
                effects.append(.modifierTapped(key))
            } else if let time, time - finger.startTime < Self.holdDelay, !finger.hasTravelled || self.key(at: finger.last) == key {
                fingers[id]?.role = .typed(key)
                effects += [.keyDown(key), .keyUp(key)]
            } else if !finger.hasTravelled {
                fingers[id]?.role = .held(key)
                effects.append(.keyDown(key))
            }
        }
        return effects
    }

    /// Another key was touched at `time`: types the keys of the fingers that were put down before
    /// `order`, down and up at once, so that none of them repeats however late its finger lifts. A
    /// modifier only goes ahead of such a key: what it is held for may yet be the trackpad's.
    private mutating func typeKeys(touchedBefore order: Int, at time: Double) -> [Effect] {
        var effects: [Effect] = []
        var modifiers: [(id: Int, key: MacKeyboardLayout.Key)] = []
        for (id, finger) in fingers.sorted(by: { $0.value.order < $1.value.order }) where finger.order < order {
            guard case .pending(let key?) = finger.role else { continue }
            // A key goes out only after those touched before it.
            guard time - finger.startTime >= Self.rolloverDelay else { break }
            if Self.isModifier(key) {
                modifiers.append((id, key))
            } else if !finger.hasTravelled {
                for modifier in modifiers {
                    fingers[modifier.id]?.role = .tappedModifier(modifier.key)
                    effects.append(.modifierTapped(modifier.key))
                }
                modifiers = []
                fingers[id]?.role = .typed(key)
                effects += [.keyDown(key), .keyUp(key)]
            }
        }
        return effects
    }

    /// The trackpad takes the whole deck. Fingers waiting on keys, or done with them, become its
    /// fingers from where they are now, so the pointer starts from there without a jump.
    private mutating func grow(at time: Double, into trackpad: inout [TouchSample]) {
        hasGrown = true
        for (id, finger) in fingers.sorted(by: { $0.key < $1.key }) {
            switch finger.role {
            case .pending, .typed: break
            default: continue
            }
            fingers[id]?.role = .trackpad
            trackpad.append(TouchSample(id: id, phase: .began, location: finger.last, timestamp: time, majorRadius: finger.lastRadius))
        }
    }

    private mutating func updateAppearance() {
        pressedKeys = Set(fingers.values.compactMap { $0.pressedKey?.id })
        if hasGrown {
            growth = 1
            return
        }
        let nearest = fingers.values
            .filter { $0.role == .trackpad && $0.hasTravelled }
            .map { distance(from: $0.last, to: keys) }
            .min()
        guard showsKeys, !regions.isEmpty, let nearest else {
            growth = 0
            return
        }
        growth = max(0, 1 - nearest / Self.approachDistance)
    }

    private func distance(from point: ViewPoint, to rect: ViewRect) -> Double {
        let dx = max(rect.minX - point.x, 0, point.x - rect.maxX)
        let dy = max(rect.minY - point.y, 0, point.y - rect.maxY)
        return (dx * dx + dy * dy).squareRoot()
    }
}
