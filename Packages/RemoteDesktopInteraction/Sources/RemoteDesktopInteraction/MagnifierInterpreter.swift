// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: Apache-2.0

/// Looking only: fingers move the picture and pinch it larger or smaller, and nothing reaches the
/// remote machine.
///
/// The picture stays under the fingers: what is between them when they land is between them as they
/// move. It never gets smaller than fitted.
public struct MagnifierInterpreter: GestureInterpreter, Hashable {
    /// By ``TouchSample/id``, while they are down.
    private var fingers: [Int: ViewPoint] = [:]

    public init() {}

    public mutating func handle(_ samples: [TouchSample], context: inout InteractionContext) -> [InteractionEffect] {
        let before = context.viewport
        var moved = fingers
        for sample in samples where sample.phase == .moved && fingers[sample.id] != nil { moved[sample.id] = sample.location }
        if moved != fingers, let (from, to) = Self.spread(fingers, moved) {
            context.viewport.pan(by: to.center - from.center)
            if from.radius > 8, to.radius > 8 { Self.zoom(&context.viewport, by: to.radius / from.radius, around: to.center) }
        }
        fingers = moved
        for sample in samples {
            switch sample.phase {
            case .began: fingers[sample.id] = sample.location
            case .ended, .cancelled: fingers[sample.id] = nil
            case .moved: break
            }
        }
        return context.viewport == before ? [] : [.viewportChanged]
    }

    /// A wheel, or two fingers on a trackpad.
    public func scroll(by delta: ViewVector, context: inout InteractionContext) -> [InteractionEffect] {
        context.viewport.pan(by: delta) == .zero ? [] : [.viewportChanged]
    }

    /// A pinch on a trackpad.
    public func magnify(by factor: Double, at location: ViewPoint, context: inout InteractionContext) -> [InteractionEffect] {
        let before = context.viewport
        Self.zoom(&context.viewport, by: factor, around: location)
        return context.viewport == before ? [] : [.viewportChanged]
    }

    private static func zoom(_ viewport: inout ViewportModel, by factor: Double, around anchor: ViewPoint) {
        guard factor.isFinite, factor > 0, factor != 1 else { return }
        viewport.setScale(max(viewport.scale * factor, viewport.fitScale), around: anchor)
    }

    /// The middle of the fingers and how far they are from it on average, before and after a move.
    private static func spread(_ old: [Int: ViewPoint], _ new: [Int: ViewPoint]) -> (from: (center: ViewPoint, radius: Double), to: (center: ViewPoint, radius: Double))? {
        func measure(_ points: [ViewPoint]) -> (center: ViewPoint, radius: Double) {
            let count = Double(points.count)
            let center = ViewPoint(x: points.reduce(0) { $0 + $1.x } / count, y: points.reduce(0) { $0 + $1.y } / count)
            return (center, points.reduce(0) { $0 + $1.distance(to: center) } / count)
        }
        guard !old.isEmpty else { return nil }
        return (measure(old.keys.sorted().compactMap { old[$0] }), measure(old.keys.sorted().compactMap { new[$0] }))
    }

    public mutating func advance(to time: Double, context: inout InteractionContext) -> [InteractionEffect] { [] }

    public var nextDeadline: Double? { nil }

    public mutating func cancel(context: inout InteractionContext) -> [InteractionEffect] {
        fingers.removeAll()
        return []
    }

    public var isIdle: Bool { fingers.isEmpty }
}
