// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: Apache-2.0
//
// Dot-field physics, ripples and palette adapted from Receptor
// (https://github.com/flewgg/Receptor), Copyright © 2026 Flew, MIT License.

public import CoreGraphics
public import Foundation
import simd

/// One finger touch on the trackpad surface, in the surface's view points (top-left origin).
public struct TrackpadTouch: Sendable, Hashable {
    public enum Phase: Sendable, Hashable {
        case began
        case moved
        case ended
        case cancelled
    }

    public var id: Int
    public var phase: Phase
    public var location: CGPoint
    public var timestamp: TimeInterval
    /// Contact size normalised to Receptor's ~0.35...2.0 scale (1 for a typical fingertip).
    public var size: Float

    public init(id: Int, phase: Phase, location: CGPoint, timestamp: TimeInterval, size: Float = 1) {
        self.id = id
        self.phase = phase
        self.location = location
        self.timestamp = timestamp
        self.size = size
    }

    /// Maps a UIKit contact radius in points (about 22 pt for a typical fingertip) to Receptor's
    /// contact-size scale. Returns 1 when the platform does not report a radius.
    public static func normalizedSize(majorRadius: Double) -> Float {
        guard majorRadius > 0, majorRadius.isFinite else { return 1 }
        return min(max(Float(majorRadius / 22), 0.35), 2)
    }
}

/// The dimensions and dot spacing of a trackpad field, measured in millimetres for the simulation
/// and mapped to view points at ``pointsPerMillimeter``.
public struct TrackpadFieldGeometry: Sendable, Hashable {
    /// Resting distance between neighbouring dots, in millimetres (15 pt at 5 pt/mm).
    public static let dotSpacing: Float = 3
    /// Points per millimetre used to match Receptor's proportions on a Retina display.
    public static let defaultPointsPerMillimeter: Float = 5

    public var viewportSize: CGSize
    /// The rectangle inside ``viewportSize`` across which dots are laid out, in points.
    public var gridRect: CGRect
    public var pointsPerMillimeter: Float

    public init(
        viewportSize: CGSize = .zero,
        gridRect: CGRect? = nil,
        pointsPerMillimeter: Float = defaultPointsPerMillimeter
    ) {
        self.viewportSize = viewportSize
        self.gridRect = gridRect ?? CGRect(origin: .zero, size: viewportSize)
        self.pointsPerMillimeter = pointsPerMillimeter
    }

    /// The resting positions of all dots in millimetres, top-left origin.
    public func restPositions() -> [SIMD2<Float>] {
        guard gridRect.width >= 1, gridRect.height >= 1, pointsPerMillimeter > 0, pointsPerMillimeter.isFinite else {
            return []
        }
        let origin = SIMD2(Float(gridRect.minX), Float(gridRect.minY)) / pointsPerMillimeter
        let size = SIMD2(Float(gridRect.width), Float(gridRect.height)) / pointsPerMillimeter
        let columns = max(1, Int(size.x / Self.dotSpacing))
        let rows = max(1, Int(size.y / Self.dotSpacing))
        let step = size / SIMD2(Float(columns), Float(rows))

        var positions: [SIMD2<Float>] = []
        positions.reserveCapacity(rows * columns)
        for row in 0..<rows {
            for column in 0..<columns {
                positions.append(origin + (SIMD2(Float(column), Float(row)) + 0.5) * step)
            }
        }
        return positions
    }
}

/// An expanding ring wave spawned when a quick, still tap lifts from the trackpad.
public struct TrackpadRipple: Sendable, Hashable {
    public let center: SIMD2<Float>
    public let color: SIMD3<Float>
    public let birth: TimeInterval
    public let strength: Float

    public init(center: SIMD2<Float>, color: SIMD3<Float>, birth: TimeInterval, strength: Float) {
        self.center = center
        self.color = color
        self.birth = birth
        self.strength = min(max(strength, 0), 1)
    }

    public var lifetime: TimeInterval { 0.45 + 0.5 * Double(strength) }
    public var reach: Float { 12 + 68 * strength }

    public func isAlive(at time: TimeInterval) -> Bool {
        time >= birth && time - birth <= lifetime
    }

    public func radius(at time: TimeInterval) -> Float {
        let remaining = 1 - progress(at: time)
        return 2 + (reach - 2) * (1 - remaining * remaining)
    }

    public func amplitude(at time: TimeInterval) -> Float {
        let remaining = 1 - progress(at: time)
        return (0.35 + 0.65 * strength) * remaining * remaining
    }

    private func progress(at time: TimeInterval) -> Float {
        min(max(Float((time - birth) / lifetime), 0), 1)
    }
}

/// Tracks active fingers and tap ripples on the trackpad and encodes them for the GPU dot field.
public struct TrackpadField: Sendable {
    public struct Finger: Sendable, Hashable {
        public let slot: Int
        public var position: SIMD2<Float>
        public var velocity: SIMD2<Float>
        public var size: Float
        public var lastSeen: TimeInterval
        public var touchBegan: TimeInterval
        public var touchOrigin: SIMD2<Float>
        public var travel: Float
        public var peakSize: Float
    }

    public static let tapMaximumDuration: TimeInterval = 0.28
    /// Maximum travel in millimetres for a lift to count as a tap (12.5 pt at 5 pt/mm).
    public static let tapMaximumTravel: Float = 2.5
    /// How long the spring and glow simulation keeps running after the last touch or ripple ends.
    public static let settleDuration: TimeInterval = 3.5
    public static let maximumFingers = 16
    public static let maximumRipples = 16

    /// Idle gap before a stationary touch's velocity begins decaying toward zero, in seconds.
    /// Wider than a 60 Hz touch interval so steady drags keep full velocity while held-still
    /// fingers stop dragging smoothly.
    private static let velocityDecayDelay: Float = 0.02

    static let palette: [SIMD3<Float>] = [
        SIMD3(0.36, 0.72, 1.00),
        SIMD3(1.00, 0.44, 0.74),
        SIMD3(1.00, 0.74, 0.34),
        SIMD3(0.44, 0.94, 0.66),
        SIMD3(0.70, 0.56, 1.00),
        SIMD3(1.00, 0.54, 0.44),
        SIMD3(0.48, 0.92, 0.95),
        SIMD3(0.95, 0.90, 0.48),
        SIMD3(0.84, 0.62, 1.00),
        SIMD3(0.64, 0.86, 0.48),
    ]

    public var geometry: TrackpadFieldGeometry
    public var reducesMotion = false
    public private(set) var fingers: [Int: Finger] = [:]
    public private(set) var ripples: [TrackpadRipple] = []
    private var tapSizeRange: ClosedRange<Float> = 0.35...1.5
    private var settledAfter: TimeInterval = 0

    public init(geometry: TrackpadFieldGeometry = TrackpadFieldGeometry()) {
        self.geometry = geometry
    }

    public mutating func reset(geometry: TrackpadFieldGeometry) {
        self.geometry = geometry
        fingers.removeAll()
        ripples.removeAll()
    }

    public mutating func keepAnimating(until time: TimeInterval) {
        settledAfter = max(settledAfter, time)
    }

    public func isAnimating(at time: TimeInterval) -> Bool {
        time < settledAfter
    }

    /// Applies one incremental batch of touch updates (only the touches whose state changed).
    public mutating func apply(_ touches: [TrackpadTouch], at overrideTime: TimeInterval? = nil) {
        guard !touches.isEmpty, geometry.pointsPerMillimeter > 0 else { return }
        var latestTime: TimeInterval?
        for touch in touches {
            let time = overrideTime ?? touch.timestamp
            latestTime = latestTime.map { max($0, time) } ?? time
            let position = SIMD2(Float(touch.location.x), Float(touch.location.y)) / geometry.pointsPerMillimeter

            switch touch.phase {
            case .began:
                let slot = fingers[touch.id]?.slot ?? nextSlot()
                fingers[touch.id] = Finger(
                    slot: slot,
                    position: position,
                    velocity: .zero,
                    size: touch.size,
                    lastSeen: time,
                    touchBegan: time,
                    touchOrigin: position,
                    travel: 0,
                    peakSize: touch.size
                )
            case .moved:
                if var finger = fingers[touch.id] {
                    update(&finger, position: position, size: touch.size, time: time)
                    fingers[touch.id] = finger
                } else {
                    fingers[touch.id] = Finger(
                        slot: nextSlot(),
                        position: position,
                        velocity: .zero,
                        size: touch.size,
                        lastSeen: time,
                        touchBegan: time,
                        touchOrigin: position,
                        travel: 0,
                        peakSize: touch.size
                    )
                }
            case .ended:
                guard var finger = fingers.removeValue(forKey: touch.id) else { continue }
                finger.travel = max(finger.travel, simd_distance(position, finger.touchOrigin))
                finger.peakSize = max(finger.peakSize, touch.size)
                lift(finger, at: time)
            case .cancelled:
                fingers.removeValue(forKey: touch.id)
            }
        }
        if let latestTime {
            keepAnimating(until: latestTime + Self.settleDuration)
        }
    }

    /// Drops every active finger without spawning ripples, letting existing glow and springs settle.
    public mutating func cancelAll(at time: TimeInterval) {
        guard !fingers.isEmpty else { return }
        fingers.removeAll()
        keepAnimating(until: time + Self.settleDuration)
    }

    mutating func encodeState(
        at time: TimeInterval,
        fingers fingerStates: inout [TrackpadFingerState],
        ripples rippleStates: inout [TrackpadRippleState]
    ) -> (fingerCount: Int, rippleCount: Int) {
        ripples.removeAll { !$0.isAlive(at: time) }
        if !fingers.isEmpty || !ripples.isEmpty {
            keepAnimating(until: time + Self.settleDuration)
        }

        let orderedFingers = fingers.values.sorted { $0.slot < $1.slot }.prefix(Self.maximumFingers)
        for (index, finger) in orderedFingers.enumerated() {
            let idle = Float(max(0, time - finger.lastSeen))
            let velocity = idle > Self.velocityDecayDelay
                ? finger.velocity * exp(-40 * (idle - Self.velocityDecayDelay))
                : finger.velocity
            fingerStates[index] = TrackpadFingerState(
                color: SIMD4(Self.color(forSlot: finger.slot), 1),
                position: finger.position,
                velocity: velocity,
                size: finger.size,
                isTouching: true
            )
        }
        let visibleRipples = ripples.prefix(Self.maximumRipples)
        for (index, ripple) in visibleRipples.enumerated() {
            rippleStates[index] = TrackpadRippleState(
                color: SIMD4(ripple.color, 1),
                center: ripple.center,
                radius: ripple.radius(at: time),
                amplitude: ripple.amplitude(at: time)
            )
        }
        return (orderedFingers.count, visibleRipples.count)
    }

    private func update(_ finger: inout Finger, position: SIMD2<Float>, size: Float, time: TimeInterval) {
        let elapsed = Float(time - finger.lastSeen)
        if elapsed > 0.001 {
            let measured = (position - finger.position) / elapsed
            finger.velocity += (measured - finger.velocity) * min(1, 40 * elapsed)
        }
        finger.position = position
        finger.size = size
        finger.lastSeen = time
        finger.travel = max(finger.travel, simd_distance(position, finger.touchOrigin))
        finger.peakSize = max(finger.peakSize, size)
    }

    private mutating func lift(_ finger: Finger, at time: TimeInterval) {
        guard !reducesMotion,
              time >= finger.touchBegan,
              time - finger.touchBegan < Self.tapMaximumDuration,
              finger.travel < Self.tapMaximumTravel,
              finger.peakSize > 0
        else { return }

        tapSizeRange = min(tapSizeRange.lowerBound, finger.peakSize)...max(tapSizeRange.upperBound, finger.peakSize)
        let span = tapSizeRange.upperBound - tapSizeRange.lowerBound
        let strength = span > 0 ? (finger.peakSize - tapSizeRange.lowerBound) / span : 0.5

        if ripples.count == Self.maximumRipples {
            ripples.removeFirst()
        }
        ripples.append(
            TrackpadRipple(center: finger.touchOrigin, color: Self.color(forSlot: finger.slot), birth: time, strength: strength)
        )
    }

    private func nextSlot() -> Int {
        let usedSlots = Set(fingers.values.map(\.slot))
        var slot = 0
        while usedSlots.contains(slot) {
            slot += 1
        }
        return slot
    }

    public static func color(forSlot slot: Int) -> SIMD3<Float> {
        palette[abs(slot) % palette.count]
    }
}
