import UIKit
import MetalKit
import simd

/// Native ink layer, standing in for board.js's Canvas2D `inkCtx`. Not wired into the
/// production view yet — see `CanvasViewController`'s test toggle.
final class InkMetalView: MTKView {
    private var commandQueue: MTLCommandQueue!
    private var pipelineState: MTLRenderPipelineState!

    private let scene = SceneGraph()
    private var activePoints: [InkPoint] = []
    private var activeStyle = InkStyle(tool: .pen, size: 3.5, colorIndex: 0, simulatePressure: false)

    /// Fingers pan/pinch-zoom; the Pencil draws (below).
    private let cameraController = CameraGestureController()

    override init(frame frameRect: CGRect, device: MTLDevice?) {
        super.init(frame: frameRect, device: device ?? MTLCreateSystemDefaultDevice())
        configure()
    }

    required init(coder: NSCoder) {
        super.init(coder: coder)
        if device == nil { device = MTLCreateSystemDefaultDevice() }
        configure()
    }

    private func configure() {
        guard let device else { fatalError("Metal is not available on this device") }
        commandQueue = device.makeCommandQueue()
        colorPixelFormat = .bgra8Unorm
        clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0) // transparent: sits over the web paper
        isPaused = false
        enableSetNeedsDisplay = false
        isMultipleTouchEnabled = true
        isOpaque = false
        backgroundColor = .clear
        preferredFramesPerSecond = 120 // ProMotion's full adaptive range, not a fixed 60Hz default
        cameraController.onCameraChange = { [weak self] _ in self?.draw() }

        guard let library = device.makeDefaultLibrary() else {
            fatalError("Metal shader library not found — check InkRenderer.metal is in the Canvas target")
        }
        let descriptor = MTLRenderPipelineDescriptor()
        descriptor.vertexFunction = library.makeFunction(name: "ink_vertex")
        descriptor.fragmentFunction = library.makeFunction(name: "ink_fragment")
        descriptor.colorAttachments[0].pixelFormat = colorPixelFormat
        descriptor.colorAttachments[0].isBlendingEnabled = true
        descriptor.colorAttachments[0].rgbBlendOperation = .add
        descriptor.colorAttachments[0].alphaBlendOperation = .add
        descriptor.colorAttachments[0].sourceRGBBlendFactor = .sourceAlpha
        descriptor.colorAttachments[0].sourceAlphaBlendFactor = .sourceAlpha
        descriptor.colorAttachments[0].destinationRGBBlendFactor = .oneMinusSourceAlpha
        descriptor.colorAttachments[0].destinationAlphaBlendFactor = .oneMinusSourceAlpha
        do {
            pipelineState = try device.makeRenderPipelineState(descriptor: descriptor)
        } catch {
            fatalError("Failed to build ink pipeline: \(error)")
        }
    }

    // MARK: - Pencil / touch input

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        let pencilTouches = touches.filter { $0.type == .pencil }
        let fingerTouches = touches.subtracting(pencilTouches)

        // Pencil landing while fingers/palm are down freezes the camera gesture and
        // reverts a too-recent accidental pan.
        if let pencilTouch = pencilTouches.first, activePoints.isEmpty {
            cameraController.suspendForPencilDown()
            activePoints = [samplePoint(pencilTouch)]
            draw()
        }
        // A finger landing while the Pencil is already drawing is dropped entirely.
        if !fingerTouches.isEmpty, activePoints.isEmpty {
            cameraController.touchesBegan(fingerTouches, in: self)
        }
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        let pencilTouches = touches.filter { $0.type == .pencil }
        if !activePoints.isEmpty, let pencilTouch = pencilTouches.first {
            // Coalesced touches: don't drop samples between display refreshes.
            for coalesced in event?.coalescedTouches(for: pencilTouch) ?? [pencilTouch] {
                activePoints.append(samplePoint(coalesced))
            }
            draw()
        }
        let fingerTouches = touches.subtracting(pencilTouches)
        if !fingerTouches.isEmpty {
            cameraController.touchesMoved(fingerTouches, in: self)
        }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        let pencilTouches = touches.filter { $0.type == .pencil }
        if !pencilTouches.isEmpty { commitActiveStroke() }
        let fingerTouches = touches.subtracting(pencilTouches)
        if !fingerTouches.isEmpty {
            cameraController.touchesEnded(fingerTouches, cancelled: false)
        }
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        let pencilTouches = touches.filter { $0.type == .pencil }
        if !pencilTouches.isEmpty {
            activePoints = []
            draw()
        }
        let fingerTouches = touches.subtracting(pencilTouches)
        if !fingerTouches.isEmpty {
            cameraController.touchesEnded(fingerTouches, cancelled: true)
        }
    }

    private func samplePoint(_ touch: UITouch) -> InkPoint {
        let location = touch.location(in: self)
        // World space, not screen space — the camera applies only at render time.
        let world = cameraController.camera.screenToWorld(SIMD2(Double(location.x), Double(location.y)))
        let pressure = touch.type == .pencil
            ? Double(touch.force / max(touch.maximumPossibleForce, 0.001))
            : 0.5 // simulatePressure covers finger touches inside perfect-freehand itself
        return InkPoint(x: world.x, y: world.y, pressure: pressure)
    }

    private func commitActiveStroke() {
        guard !activePoints.isEmpty else { return }
        scene.add(.ink(points: activePoints, style: activeStyle), author: .user)
        activePoints = []
        draw()
    }

    // MARK: - Rendering

    // MTKView's per-frame hook is its own parameterless draw(), not UIView's draw(_ rect:).
    override func draw() {
        guard let drawable = currentDrawable,
              let descriptor = currentRenderPassDescriptor,
              let commandBuffer = commandQueue.makeCommandBuffer(),
              let encoder = commandBuffer.makeRenderCommandEncoder(descriptor: descriptor) else { return }
        encoder.setRenderPipelineState(pipelineState)

        for element in scene.sortedByZ {
            guard case let .ink(points, style) = element.props else { continue }
            encode(points: points, style: style, encoder: encoder, last: true)
        }
        if !activePoints.isEmpty {
            encode(points: activePoints, style: activeStyle, encoder: encoder, last: false)
        }

        encoder.endEncoding()
        commandBuffer.present(drawable)
        commandBuffer.commit()
    }

    private func encode(points: [InkPoint], style: InkStyle, encoder: MTLRenderCommandEncoder, last: Bool) {
        guard let device else { return }
        let jsPoints = points.map { [$0.x, $0.y, $0.pressure] }
        let outline = StrokeOutline.shared.outline(
            points: jsPoints,
            size: style.size,
            thinning: style.tool == .highlighter ? 0 : 0.62,
            smoothing: style.tool == .highlighter ? 0.6 : 0.55,
            streamline: style.tool == .highlighter ? 0.45 : 0.3,
            simulatePressure: style.simulatePressure,
            last: last)
        var vertices = StrokeTessellator.triangulate(outline: outline)
        guard !vertices.isEmpty else { return }

        guard let buffer = device.makeBuffer(bytes: &vertices,
                                              length: vertices.count * MemoryLayout<SIMD2<Float>>.stride,
                                              options: .storageModeShared) else { return }

        var uniforms = InkUniforms(transform: pixelToClipTransform() * cameraController.camera.worldToPixelMatrix(),
                                    color: color(for: style))
        encoder.setVertexBuffer(buffer, offset: 0, index: 0)
        encoder.setVertexBytes(&uniforms, length: MemoryLayout<InkUniforms>.stride, index: 1)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: vertices.count)
    }

    /// View-pixel space (origin top-left, y down) → Metal clip space (origin center, y up).
    private func pixelToClipTransform() -> matrix_float4x4 {
        let w = Float(max(drawableSize.width, 1))
        let h = Float(max(drawableSize.height, 1))
        return matrix_float4x4(columns: (
            SIMD4(2 / w, 0, 0, 0),
            SIMD4(0, -2 / h, 0, 0),
            SIMD4(0, 0, 1, 0),
            SIMD4(-1, 1, 0, 1)
        ))
    }

    private func color(for style: InkStyle) -> SIMD4<Float> {
        switch style.tool { // placeholder until palette.js's theme colors are ported
        case .highlighter: return SIMD4(1, 0.85, 0.2, 0.35)
        case .eraser: return SIMD4(0, 0, 0, 0)
        case .pen: return SIMD4(0, 0, 0, 1)
        }
    }
}

private struct InkUniforms {
    var transform: matrix_float4x4
    var color: SIMD4<Float>
}
