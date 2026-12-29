// Copyright © 2026 Turing Software, LLC
// SPDX-License-Identifier: Apache-2.0
//
// Metal field renderer and display-link pacing adapted from Receptor
// (https://github.com/flewgg/Receptor), Copyright © 2026 Flew, MIT License.

public import CoreGraphics
public import Foundation
import Metal
public import QuartzCore

/// Draws the input deck's trackpad dot field into a `CAMetalLayer` it owns.
///
/// The renderer belongs to the session model so its Metal pipelines and layer survive view
/// rebuilds (rotation, folding, keyboard toggles). GPU resources are built lazily on the first
/// layout or offscreen draw so headless tests pay nothing for them.
///
/// Drawing stops as soon as the springs and glows have settled, and suspends synchronously when
/// the app leaves the foreground so no GPU work is submitted in the background.
@MainActor
public final class TrackpadRenderer: NSObject {
    public static let pixelFormat: MTLPixelFormat = .rgba16Float

    private struct GPU {
        let device: any MTLDevice
        let commandQueue: any MTLCommandQueue
        let updatePipeline: any MTLComputePipelineState
        let renderPipeline: any MTLRenderPipelineState
    }

    public let layer = CAMetalLayer()
    public private(set) var field = TrackpadField()

    private var gpu: GPU?
    private var gpuFailed = false
    private var displayLink: CAMetalDisplayLink?
    private let renderPassDescriptor = MTLRenderPassDescriptor()
    private var dotBuffer: (any MTLBuffer)?
    private var dotCount = 0
    private var fingerStates = [TrackpadFingerState](repeating: TrackpadFingerState(), count: TrackpadField.maximumFingers)
    private var rippleStates = [TrackpadRippleState](repeating: TrackpadRippleState(), count: TrackpadField.maximumRipples)
    private var viewportSize: CGSize = .zero
    private var pixelsPerPoint: CGFloat = 2
    private var maximumFramesPerSecond = 120
    private var isAttached = false
    private var isDrawingSuspended = false
    private var needsFreshFrame = false
    private var lastFrameTime: TimeInterval?

    public override init() {
        super.init()
        layer.pixelFormat = Self.pixelFormat
        layer.colorspace = CGColorSpace(name: CGColorSpace.extendedSRGB)
        layer.wantsExtendedDynamicRangeContent = true
        layer.isOpaque = false
        layer.framebufferOnly = true
        // The host view resizes the layer during layout; implicit animations would lag behind.
        layer.actions = ["bounds": NSNull(), "position": NSNull(), "contents": NSNull(), "transform": NSNull()]

        renderPassDescriptor.colorAttachments[0].loadAction = .clear
        renderPassDescriptor.colorAttachments[0].storeAction = .store
        renderPassDescriptor.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
    }

    isolated deinit {
        displayLink?.invalidate()
    }

    /// Updates the layer's dimensions and rebuilds the resting dot grid when they change.
    public func setLayout(
        viewportSize: CGSize,
        gridRect: CGRect? = nil,
        pixelsPerPoint: CGFloat,
        maximumFramesPerSecond: Int = 120
    ) {
        guard viewportSize.width >= 1, viewportSize.height >= 1, pixelsPerPoint > 0, pixelsPerPoint.isFinite else {
            return
        }
        let scale = pixelsPerPoint
        let resolvedGrid = gridRect ?? CGRect(origin: .zero, size: viewportSize)
        let geometry = TrackpadFieldGeometry(viewportSize: viewportSize, gridRect: resolvedGrid)
        let drawableSize = CGSize(
            width: (viewportSize.width * scale).rounded(),
            height: (viewportSize.height * scale).rounded()
        )
        let geometryChanged = geometry != field.geometry || dotBuffer == nil

        self.viewportSize = viewportSize
        self.pixelsPerPoint = scale
        self.maximumFramesPerSecond = max(30, maximumFramesPerSecond)

        let sizeChanged = layer.drawableSize != drawableSize || layer.contentsScale != scale
        if layer.contentsScale != scale { layer.contentsScale = scale }
        if layer.drawableSize != drawableSize { layer.drawableSize = drawableSize }

        guard let gpu = ensureGPU() else { return }
        applyFrameRateRange()
        if geometryChanged {
            field.geometry = geometry
            rebuildDots(using: gpu)
        }
        if geometryChanged || sizeChanged {
            needsFreshFrame = true
        }
        wake()
    }

    /// Tells the renderer whether its layer is currently mounted in a window.
    public func setAttached(_ attached: Bool) {
        guard isAttached != attached else { return }
        isAttached = attached
        if attached {
            needsFreshFrame = true
            wake()
        } else {
            pauseDisplayLink()
        }
    }

    /// Disables dot displacement and tap ripples while Reduce Motion is on, keeping gentle glow.
    public func setReducesMotion(_ reducesMotion: Bool) {
        guard field.reducesMotion != reducesMotion else { return }
        field.reducesMotion = reducesMotion
        needsFreshFrame = true
        if isAttached { wake() }
    }

    /// Feeds incremental trackpad touches into the simulation and wakes the display link.
    public func apply(_ touches: [TrackpadTouch], at overrideTime: TimeInterval? = nil) {
        guard !touches.isEmpty else { return }
        field.apply(touches, at: overrideTime)
        wake()
    }

    /// Releases every active finger without spawning ripples.
    public func cancelAll(at time: TimeInterval? = nil) {
        guard !field.fingers.isEmpty else { return }
        field.cancelAll(at: time ?? CACurrentMediaTime())
        wake()
    }

    /// Stops all GPU drawing synchronously before the app leaves the foreground.
    public func suspendDrawing() {
        isDrawingSuspended = true
        pauseDisplayLink()
    }

    /// Resumes drawing after ``suspendDrawing()`` and refreshes the layer once attached.
    public func resumeDrawing() {
        guard isDrawingSuspended else { return }
        isDrawingSuspended = false
        needsFreshFrame = true
        wake()
    }

    /// Permanently tears down the display link when the session closes.
    public func invalidate() {
        pauseDisplayLink()
        displayLink?.invalidate()
        displayLink = nil
    }

    /// Advances the simulation to `time` and encodes one frame into `target`. For tests.
    public func renderOffscreen(
        into target: any MTLTexture,
        viewportSize: CGSize,
        gridRect: CGRect? = nil,
        pixelsPerPoint: CGFloat,
        time: TimeInterval
    ) -> Bool {
        guard let gpu = ensureGPU() else { return false }
        let geometry = TrackpadFieldGeometry(viewportSize: viewportSize, gridRect: gridRect ?? CGRect(origin: .zero, size: viewportSize))
        if geometry != field.geometry || dotBuffer == nil {
            field.geometry = geometry
            rebuildDots(using: gpu)
        }
        guard dotCount > 0, let commandBuffer = gpu.commandQueue.makeCommandBuffer() else { return false }
        encodeFrame(
            into: commandBuffer,
            target: target,
            viewportSize: viewportSize,
            pixelsPerPoint: pixelsPerPoint,
            time: time,
            gpu: gpu
        )
        commandBuffer.commit()
        commandBuffer.waitUntilCompleted()
        return commandBuffer.status == .completed
    }

    /// Creates a shared `rgba16Float` render target on this renderer's device. For tests.
    public func makeOffscreenTarget(pixelWidth: Int, pixelHeight: Int) -> (any MTLTexture)? {
        guard let gpu = ensureGPU(), pixelWidth > 0, pixelHeight > 0 else { return nil }
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: Self.pixelFormat,
            width: pixelWidth,
            height: pixelHeight,
            mipmapped: false
        )
        descriptor.usage = [.renderTarget, .shaderRead]
        descriptor.storageMode = .shared
        return gpu.device.makeTexture(descriptor: descriptor)
    }

    // MARK: Rendering

    private func wake() {
        guard isAttached, !isDrawingSuspended, dotCount > 0,
              viewportSize.width >= 1, viewportSize.height >= 1,
              let link = displayLink, link.isPaused
        else { return }
        link.isPaused = false
    }

    private func pauseDisplayLink() {
        if let link = displayLink, !link.isPaused {
            link.isPaused = true
        }
        lastFrameTime = nil
    }

    private func render(_ drawable: any CAMetalDrawable) {
        guard isAttached, !isDrawingSuspended, dotCount > 0,
              viewportSize.width >= 1, viewportSize.height >= 1,
              let gpu, let commandBuffer = gpu.commandQueue.makeCommandBuffer()
        else {
            pauseDisplayLink()
            return
        }
        let expectedWidth = Int(layer.drawableSize.width)
        let expectedHeight = Int(layer.drawableSize.height)
        let matchesLayout = drawable.texture.width == expectedWidth && drawable.texture.height == expectedHeight

        let now = CACurrentMediaTime()
        encodeFrame(
            into: commandBuffer,
            target: drawable.texture,
            viewportSize: viewportSize,
            pixelsPerPoint: pixelsPerPoint,
            time: now,
            gpu: gpu
        )
        commandBuffer.present(drawable)
        commandBuffer.commit()

        if matchesLayout {
            needsFreshFrame = false
        }
        // Keep running if the drawable came from before a resize so the new size is drawn next.
        if !needsFreshFrame, !field.isAnimating(at: now) {
            pauseDisplayLink()
        }
    }

    private func encodeFrame(
        into commandBuffer: any MTLCommandBuffer,
        target: any MTLTexture,
        viewportSize: CGSize,
        pixelsPerPoint: CGFloat,
        time: TimeInterval,
        gpu: GPU
    ) {
        guard let dotBuffer, dotCount > 0 else { return }

        let animating = field.isAnimating(at: time)
        let deltaTime: Float
        if let lastFrameTime {
            deltaTime = Float(min(max(time - lastFrameTime, 0), 1.0 / 30))
        } else {
            // Wake with one step when a finger just landed so glow appears on the very first frame;
            // stay at zero when only refreshing the resting grid.
            deltaTime = animating ? 1.0 / 120 : 0
        }
        lastFrameTime = time

        let counts = field.encodeState(at: time, fingers: &fingerStates, ripples: &rippleStates)
        var uniforms = TrackpadFieldUniforms(
            viewport: SIMD4(
                Float(viewportSize.width),
                Float(viewportSize.height),
                Float(pixelsPerPoint),
                field.geometry.pointsPerMillimeter
            ),
            timing: SIMD4(
                deltaTime,
                1 - exp(-deltaTime / 0.04),
                1 - exp(-deltaTime / 0.55),
                field.reducesMotion ? 0 : 1
            ),
            counts: SIMD4(
                UInt32(max(1, (deltaTime * 240).rounded(.up))),
                UInt32(counts.fingerCount),
                UInt32(counts.rippleCount),
                UInt32(dotCount)
            )
        )

        if let compute = commandBuffer.makeComputeCommandEncoder() {
            compute.label = "Update Trackpad Dots"
            compute.setComputePipelineState(gpu.updatePipeline)
            compute.setBuffer(dotBuffer, offset: 0, index: 0)
            compute.setBytes(&uniforms, length: MemoryLayout<TrackpadFieldUniforms>.stride, index: 1)
            compute.setBytes(fingerStates, length: MemoryLayout<TrackpadFingerState>.stride * fingerStates.count, index: 2)
            compute.setBytes(rippleStates, length: MemoryLayout<TrackpadRippleState>.stride * rippleStates.count, index: 3)
            let groupWidth = max(1, gpu.updatePipeline.threadExecutionWidth)
            let groupCount = (dotCount + groupWidth - 1) / groupWidth
            compute.dispatchThreadgroups(
                MTLSize(width: groupCount, height: 1, depth: 1),
                threadsPerThreadgroup: MTLSize(width: groupWidth, height: 1, depth: 1)
            )
            compute.endEncoding()
        }

        renderPassDescriptor.colorAttachments[0].texture = target
        if let encoder = commandBuffer.makeRenderCommandEncoder(descriptor: renderPassDescriptor) {
            encoder.label = "Draw Trackpad Dots"
            encoder.setRenderPipelineState(gpu.renderPipeline)
            encoder.setVertexBuffer(dotBuffer, offset: 0, index: 0)
            encoder.setVertexBytes(&uniforms, length: MemoryLayout<TrackpadFieldUniforms>.stride, index: 1)
            encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4, instanceCount: dotCount)
            encoder.endEncoding()
        }
        renderPassDescriptor.colorAttachments[0].texture = nil
    }

    // MARK: GPU setup

    private func ensureGPU() -> GPU? {
        if let gpu { return gpu }
        if gpuFailed { return nil }
        guard let device = MTLCreateSystemDefaultDevice(),
              let commandQueue = device.makeCommandQueue()
        else {
            gpuFailed = true
            return nil
        }
        commandQueue.label = "Marionette trackpad"
        do {
            let library = try device.makeLibrary(source: TrackpadShaders.source, options: nil)
            guard let updateFunction = library.makeFunction(name: TrackpadShaders.updateFunction),
                  let vertexFunction = library.makeFunction(name: TrackpadShaders.vertexFunction),
                  let fragmentFunction = library.makeFunction(name: TrackpadShaders.fragmentFunction)
            else {
                gpuFailed = true
                return nil
            }
            let updatePipeline = try device.makeComputePipelineState(function: updateFunction)
            let descriptor = MTLRenderPipelineDescriptor()
            descriptor.label = "Marionette trackpad dots"
            descriptor.vertexFunction = vertexFunction
            descriptor.fragmentFunction = fragmentFunction
            let attachment = descriptor.colorAttachments[0]!
            attachment.pixelFormat = Self.pixelFormat
            attachment.isBlendingEnabled = true
            attachment.sourceRGBBlendFactor = .one
            attachment.destinationRGBBlendFactor = .one
            attachment.sourceAlphaBlendFactor = .one
            attachment.destinationAlphaBlendFactor = .oneMinusSourceAlpha
            let renderPipeline = try device.makeRenderPipelineState(descriptor: descriptor)

            let made = GPU(
                device: device,
                commandQueue: commandQueue,
                updatePipeline: updatePipeline,
                renderPipeline: renderPipeline
            )
            gpu = made
            layer.device = device

            let link = CAMetalDisplayLink(metalLayer: layer)
            link.delegate = self
            link.preferredFrameLatency = 1
            link.isPaused = true
            link.add(to: .main, forMode: .common)
            displayLink = link
            applyFrameRateRange()
            return made
        } catch {
            gpuFailed = true
            assertionFailure("Trackpad shaders failed to build: \(error)")
            return nil
        }
    }

    private func applyFrameRateRange() {
        let rate = Float(maximumFramesPerSecond)
        displayLink?.preferredFrameRateRange = CAFrameRateRange(minimum: 30, maximum: rate, preferred: rate)
    }

    private func rebuildDots(using gpu: GPU) {
        let dots = field.geometry.restPositions().map(TrackpadDot.init(rest:))
        guard !dots.isEmpty else {
            dotBuffer = nil
            dotCount = 0
            lastFrameTime = nil
            return
        }
        let length = MemoryLayout<TrackpadDot>.stride * dots.count
        guard let staging = gpu.device.makeBuffer(bytes: dots, length: length, options: .storageModeShared),
              let buffer = gpu.device.makeBuffer(length: length, options: .storageModePrivate),
              let commandBuffer = gpu.commandQueue.makeCommandBuffer(),
              let blit = commandBuffer.makeBlitCommandEncoder()
        else {
            dotBuffer = nil
            dotCount = 0
            return
        }
        buffer.label = "Trackpad Dots"
        blit.copy(from: staging, sourceOffset: 0, to: buffer, destinationOffset: 0, size: length)
        blit.endEncoding()
        commandBuffer.commit()

        dotBuffer = buffer
        dotCount = dots.count
        lastFrameTime = nil
    }
}

extension TrackpadRenderer: @preconcurrency CAMetalDisplayLinkDelegate {
    public func metalDisplayLink(_ link: CAMetalDisplayLink, needsUpdate update: CAMetalDisplayLink.Update) {
        render(update.drawable)
    }
}
