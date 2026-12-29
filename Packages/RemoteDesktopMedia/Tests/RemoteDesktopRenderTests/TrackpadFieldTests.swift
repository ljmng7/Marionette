// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: Apache-2.0

import Accelerate
import CoreGraphics
import Foundation
import Metal
import Testing
@testable import RemoteDesktopRender

@Suite struct TrackpadFieldTests {
    private let geometry = TrackpadFieldGeometry(viewportSize: CGSize(width: 600, height: 375))

    private func touch(
        _ id: Int,
        _ phase: TrackpadTouch.Phase,
        at point: CGPoint = CGPoint(x: 300, y: 187.5),
        time: TimeInterval = 0,
        size: Float = 1
    ) -> TrackpadTouch {
        TrackpadTouch(id: id, phase: phase, location: point, timestamp: time, size: size)
    }

    private func encode(_ field: inout TrackpadField, at time: TimeInterval) -> (fingers: [TrackpadFingerState], ripples: [TrackpadRippleState]) {
        var fingers = [TrackpadFingerState](repeating: TrackpadFingerState(), count: TrackpadField.maximumFingers)
        var ripples = [TrackpadRippleState](repeating: TrackpadRippleState(), count: TrackpadField.maximumRipples)
        let counts = field.encodeState(at: time, fingers: &fingers, ripples: &ripples)
        return (Array(fingers.prefix(counts.fingerCount)), Array(ripples.prefix(counts.rippleCount)))
    }

    @Test func mapsPointsToMillimetresAndKeepsRestingFingersDuringIncrementalUpdates() throws {
        var field = TrackpadField(geometry: geometry)
        field.apply([touch(1, .began, at: CGPoint(x: 150, y: 187.5), time: 0)])
        // UIKit reports only the finger that moved; finger 1 must stay down.
        field.apply([touch(2, .began, at: CGPoint(x: 450, y: 187.5), time: 0.05)])
        field.apply([touch(2, .moved, at: CGPoint(x: 460, y: 187.5), time: 0.1)])

        let encoded = encode(&field, at: 0.1)
        #expect(encoded.fingers.count == 2)
        #expect(encoded.fingers[0].positionAndVelocity.x == 30)
        #expect(encoded.fingers[0].positionAndVelocity.y == 37.5)
        #expect(encoded.fingers[1].positionAndVelocity.x == 92)
    }

    @Test func aQuickStillTapStartsARipple() {
        var field = TrackpadField(geometry: geometry)
        field.apply([touch(1, .began, time: 0, size: 1.2)])
        field.apply([touch(1, .ended, time: 0.1, size: 1.2)])

        #expect(field.fingers.isEmpty)
        #expect(field.ripples.count == 1)
        #expect(encode(&field, at: 0.15).ripples.count == 1)
    }

    @Test func aLongPressOrSlideOrCancelDoesNotRipple() {
        var field = TrackpadField(geometry: geometry)
        field.apply([touch(1, .began, time: 0)])
        field.apply([touch(1, .ended, time: TrackpadField.tapMaximumDuration + 0.1)])
        #expect(field.ripples.isEmpty)

        field.apply([touch(2, .began, at: CGPoint(x: 60, y: 100), time: 1)])
        field.apply([touch(2, .moved, at: CGPoint(x: 200, y: 100), time: 1.05)])
        field.apply([touch(2, .ended, at: CGPoint(x: 200, y: 100), time: 1.1)])
        #expect(field.ripples.isEmpty)

        field.apply([touch(3, .began, time: 2)])
        field.apply([touch(3, .cancelled, time: 2.05)])
        #expect(field.ripples.isEmpty)
    }

    @Test func reduceMotionSuppressesTapRipples() {
        var field = TrackpadField(geometry: geometry)
        field.reducesMotion = true
        field.apply([touch(1, .began, time: 0, size: 1.2)])
        field.apply([touch(1, .ended, time: 0.08, size: 1.2)])
        #expect(field.ripples.isEmpty)
    }

    @Test func firmerTapsMakeStrongerRipples() {
        var field = TrackpadField(geometry: geometry)
        field.apply([touch(1, .began, time: 0, size: 0.4)])
        field.apply([touch(1, .ended, time: 0.05, size: 0.4)])
        field.apply([touch(2, .began, time: 1, size: 1.6)])
        field.apply([touch(2, .ended, time: 1.05, size: 1.6)])

        #expect(field.ripples.count == 2)
        #expect(field.ripples[0].strength < field.ripples[1].strength)
    }

    @Test func ripplesExpireAfterTheirLifetime() throws {
        var field = TrackpadField(geometry: geometry)
        field.apply([touch(1, .began, time: 0)])
        field.apply([touch(1, .ended, time: 0.05)])
        let ripple = try #require(field.ripples.first)
        #expect(encode(&field, at: 0.05 + ripple.lifetime + 0.01).ripples.isEmpty)
    }

    @Test func idleFingerVelocityDecaysAfterTouchEventsStop() throws {
        var field = TrackpadField(geometry: geometry)
        field.apply([touch(1, .began, at: CGPoint(x: 100, y: 100), time: 0)])
        field.apply([touch(1, .moved, at: CGPoint(x: 150, y: 100), time: 0.016)])

        let moving = try #require(encode(&field, at: 0.02).fingers.first)
        let stationary = try #require(encode(&field, at: 0.2).fingers.first)
        #expect(moving.positionAndVelocity.z > 100)
        #expect(stationary.positionAndVelocity.z < moving.positionAndVelocity.z * 0.05)
    }

    @Test func givesEachSimultaneousFingerItsOwnColorSlotAndCapsShaderLimit() {
        var field = TrackpadField(geometry: geometry)
        let touches = (0..<30).map { touch($0, .began, time: 0) }
        field.apply(touches)
        let slots = Set(field.fingers.values.map(\.slot))
        #expect(slots.count == 30)
        #expect(encode(&field, at: 0).fingers.count == TrackpadField.maximumFingers)
    }

    @Test func gpuStructLayoutsMatchMetalExpectations() {
        #expect(MemoryLayout<TrackpadDot>.stride == 48)
        #expect(MemoryLayout<TrackpadFingerState>.stride == 48)
        #expect(MemoryLayout<TrackpadRippleState>.stride == 32)
        #expect(MemoryLayout<TrackpadFieldUniforms>.stride == 48)
    }
}

@MainActor
@Suite struct TrackpadRendererTests {
    private static let viewportSize = CGSize(width: 600, height: 375)
    private static let pixelsPerPoint: CGFloat = 2

    private func pixels(of target: any MTLTexture) -> [Float] {
        let count = target.width * target.height * 4
        var halves = [UInt16](repeating: 0, count: count)
        halves.withUnsafeMutableBytes { raw in
            target.getBytes(
                raw.baseAddress!,
                bytesPerRow: target.width * 4 * MemoryLayout<UInt16>.size,
                from: MTLRegionMake2D(0, 0, target.width, target.height),
                mipmapLevel: 0
            )
        }
        var floats = [Float](repeating: 0, count: count)
        halves.withUnsafeMutableBufferPointer { source in
            floats.withUnsafeMutableBufferPointer { destination in
                var sourceBuffer = vImage_Buffer(
                    data: source.baseAddress,
                    height: 1,
                    width: vImagePixelCount(count),
                    rowBytes: count * 2
                )
                var destinationBuffer = vImage_Buffer(
                    data: destination.baseAddress,
                    height: 1,
                    width: vImagePixelCount(count),
                    rowBytes: count * 4
                )
                vImageConvert_Planar16FtoPlanarF(&sourceBuffer, &destinationBuffer, vImage_Flags(kvImageNoFlags))
            }
        }
        return floats
    }

    private func brightness(
        _ pixels: [Float],
        in target: any MTLTexture,
        around point: CGPoint,
        radius: Int = 24
    ) -> Float {
        // Top-left pixel origin matches top-left view point origin.
        let centerX = Int(point.x * Self.pixelsPerPoint)
        let centerY = Int(point.y * Self.pixelsPerPoint)
        var total: Float = 0
        for y in max(0, centerY - radius)..<min(target.height, centerY + radius) {
            for x in max(0, centerX - radius)..<min(target.width, centerX + radius) {
                let index = (y * target.width + x) * 4
                total += pixels[index] + pixels[index + 1] + pixels[index + 2]
            }
        }
        return total
    }

    @Test func drawsTheRestingGridWithoutInput() throws {
        let renderer = TrackpadRenderer()
        let target = try #require(renderer.makeOffscreenTarget(
            pixelWidth: Int(Self.viewportSize.width * Self.pixelsPerPoint),
            pixelHeight: Int(Self.viewportSize.height * Self.pixelsPerPoint)
        ))
        #expect(renderer.renderOffscreen(into: target, viewportSize: Self.viewportSize, pixelsPerPoint: Self.pixelsPerPoint, time: 0))
        let image = pixels(of: target)
        #expect(brightness(image, in: target, around: CGPoint(x: 300, y: 187.5)) > 0)
    }

    @Test func lightGathersAtTheTopLeftPointOfATouchingFinger() throws {
        let renderer = TrackpadRenderer()
        let target = try #require(renderer.makeOffscreenTarget(
            pixelWidth: Int(Self.viewportSize.width * Self.pixelsPerPoint),
            pixelHeight: Int(Self.viewportSize.height * Self.pixelsPerPoint)
        ))
        // Place the finger in the top-left quadrant to prove Y is not inverted.
        let finger = CGPoint(x: 150, y: 90)
        renderer.apply([TrackpadTouch(id: 1, phase: .began, location: finger, timestamp: 0, size: 1)])
        for frame in 0..<25 {
            #expect(renderer.renderOffscreen(
                into: target,
                viewportSize: Self.viewportSize,
                pixelsPerPoint: Self.pixelsPerPoint,
                time: Double(frame) / 60
            ))
        }

        let image = pixels(of: target)
        let underFinger = brightness(image, in: target, around: finger)
        let mirroredY = brightness(image, in: target, around: CGPoint(x: finger.x, y: Self.viewportSize.height - finger.y))
        let farAway = brightness(image, in: target, around: CGPoint(x: 480, y: 300))
        #expect(underFinger > mirroredY * 3)
        #expect(underFinger > farAway * 3)
    }

    @Test func ripplesLightTheFieldAfterATap() throws {
        let renderer = TrackpadRenderer()
        let target = try #require(renderer.makeOffscreenTarget(
            pixelWidth: Int(Self.viewportSize.width * Self.pixelsPerPoint),
            pixelHeight: Int(Self.viewportSize.height * Self.pixelsPerPoint)
        ))
        let tap = CGPoint(x: 300, y: 187.5)
        renderer.apply([TrackpadTouch(id: 1, phase: .began, location: tap, timestamp: 0, size: 1.4)])
        renderer.apply([TrackpadTouch(id: 1, phase: .ended, location: tap, timestamp: 0.05, size: 1.4)])
        for frame in 0..<12 {
            #expect(renderer.renderOffscreen(
                into: target,
                viewportSize: Self.viewportSize,
                pixelsPerPoint: Self.pixelsPerPoint,
                time: 0.05 + Double(frame) / 60
            ))
        }

        let image = pixels(of: target)
        #expect(renderer.field.ripples.count == 1)
        #expect(brightness(image, in: target, around: tap, radius: 60) > brightness(image, in: target, around: CGPoint(x: 40, y: 330), radius: 60))
    }
}
