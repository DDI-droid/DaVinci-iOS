import UIKit
import MetalKit

/// The first launch's opening. A tap skips it; completion is kept only when it has finished or was skipped.
final class OpeningViewController: UIViewController {
    private let complete: () -> Void
    private var renderer: OpeningRenderer?
    private var finished = false

    init(complete: @escaping () -> Void) {
        self.complete = complete
        super.init(nibName: nil, bundle: nil)
        modalPresentationStyle = .overFullScreen
        overrideUserInterfaceStyle = .light
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("OpeningViewController is made in code") }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .white
        view.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(finish)))
        let skip = UIButton(type: .system)
        skip.setTitle("Skip", for: .normal)
        skip.addTarget(self, action: #selector(finish), for: .touchUpInside)
        skip.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(skip)
        NSLayoutConstraint.activate([skip.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor, constant: -24),
                                     skip.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -24),
                                     skip.widthAnchor.constraint(equalToConstant: 64), skip.heightAnchor.constraint(equalToConstant: 44)])
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        guard renderer == nil, !finished else { return }
        let goals = OpeningRaster.goals()
        NSLog("Opening particle count: %d", goals.reduce(0) { $0 + $1.count })
        let title = OpeningRaster.title()
        Task.detached(priority: .userInitiated) { [weak self] in
            let fluid = OpeningFluid(goals: goals)
            await MainActor.run {
                guard let self, !self.finished else { return }
                guard let device = MTLCreateSystemDefaultDevice() else { return self.fail() }
                let metal = MTKView(frame: self.view.bounds, device: device)
                metal.isAccessibilityElement = true
                metal.accessibilityLabel = "Opening animation"
                metal.accessibilityIdentifier = "opening-fluid"
                metal.autoresizingMask = [.flexibleWidth, .flexibleHeight]
                metal.isOpaque = false
                metal.backgroundColor = .clear
                metal.colorPixelFormat = .bgra8Unorm
                metal.preferredFramesPerSecond = 60
                do {
                    let renderer = try OpeningRenderer(device: device, view: metal, fluid: fluid, title: title) { [weak self] in self?.finish() }
                    self.renderer = renderer
                    metal.delegate = renderer
                    self.view.insertSubview(metal, at: 0)
                    self.view.backgroundColor = .clear
                } catch {
                    NSLog("Opening could not start: %@", "\(error)")
                    self.fail()
                }
            }
        }
    }

    private func fail() {
        finished = true
        dismiss(animated: false)
    }

    @objc private func finish() {
        guard !finished else { return }
        finished = true
        renderer?.stop()
        renderer = nil
        dismiss(animated: false, completion: complete)
    }
}

private final class OpeningRenderer: NSObject, MTKViewDelegate {
    private struct Uniforms { var params: SIMD4<Float>; var title: SIMD4<Float> }
    private let queue: MTLCommandQueue
    private let bump, cover, blur, height, metal: MTLRenderPipelineState
    private let field, covered, hill, title: MTLTexture
    private let levels: [(MTLTexture, MTLTexture)]
    private let fluid: OpeningFluid
    private let complete: () -> Void
    private var started: CFTimeInterval = 0
    private var lastFrame: CFTimeInterval = 0
    private var frameTimes: [Double] = []
    private var stopped = false

    init(device: MTLDevice, view: MTKView, fluid: OpeningFluid, title image: UIImage, complete: @escaping () -> Void) throws {
        enum Failure: Error { case noQueue, noLibrary, noTexture, noImage }
        guard let queue = device.makeCommandQueue() else { throw Failure.noQueue }
        guard let library = device.makeDefaultLibrary() else { throw Failure.noLibrary }
        func pipeline(_ vertex: String, _ fragment: String, format: MTLPixelFormat, additive: Bool = false) throws -> MTLRenderPipelineState {
            let description = MTLRenderPipelineDescriptor()
            description.vertexFunction = library.makeFunction(name: vertex)
            description.fragmentFunction = library.makeFunction(name: fragment)
            let output = description.colorAttachments[0]!
            output.pixelFormat = format
            if additive {
                output.isBlendingEnabled = true
                output.sourceRGBBlendFactor = .one; output.destinationRGBBlendFactor = .one
                output.sourceAlphaBlendFactor = .one; output.destinationAlphaBlendFactor = .one
            }
            return try device.makeRenderPipelineState(descriptor: description)
        }
        func texture(_ width: Int, _ height: Int) throws -> MTLTexture {
            let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba16Float, width: width, height: height, mipmapped: false)
            descriptor.usage = [.renderTarget, .shaderRead]
            descriptor.storageMode = .private
            guard let texture = device.makeTexture(descriptor: descriptor) else { throw Failure.noTexture }
            return texture
        }
        self.queue = queue
        self.bump = try pipeline("openingPoint", "openingBump", format: .rgba16Float, additive: true)
        self.cover = try pipeline("openingQuad", "openingCover", format: .rgba16Float)
        self.blur = try pipeline("openingQuad", "openingBlur", format: .rgba16Float)
        self.height = try pipeline("openingQuad", "openingHeight", format: .rgba16Float)
        self.metal = try pipeline("openingQuad", "openingMetal", format: view.colorPixelFormat)
        self.field = try texture(683, 512)
        self.covered = try texture(683, 512)
        self.hill = try texture(683, 512)
        self.levels = try [1, 2, 4, 8].map { k in
            (try texture((683 + k - 1) / k, 512 / k), try texture((683 + k - 1) / k, 512 / k))
        }
        guard let cg = image.cgImage else { throw Failure.noImage }
        self.title = try MTKTextureLoader(device: device).newTexture(cgImage: cg, options: [.SRGB: false])
        self.fluid = fluid
        self.complete = complete
        super.init()
    }

    func stop() { stopped = true }
    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}

    private func ease(_ a: Float, _ b: Float, _ x: Float) -> Float {
        let t = min(1, max(0, (x - a) / (b - a)))
        return t * t * t * (t * (6 * t - 15) + 10)
    }

    func draw(in view: MTKView) {
        guard !stopped, let drawable = view.currentDrawable, let command = queue.makeCommandBuffer() else { return }
        let now = CACurrentMediaTime()
        if started == 0 { started = now }
        if lastFrame > 0 { frameTimes.append((now - lastFrame) * 1000) }
        lastFrame = now
        let t = Float(now - started)
        if t >= 3.2 {
            stopped = true
            let sorted = frameTimes.sorted()
            if !sorted.isEmpty {
                #if targetEnvironment(simulator)
                let environment = "simulator"
                #else
                let environment = "device"
                #endif
                NSLog("Opening frame intervals (%@): mean %.2f ms, p95 %.2f ms, %d frames", environment, sorted.reduce(0, +) / Double(sorted.count), sorted[Int(Double(sorted.count - 1) * 0.95)], sorted.count)
            }
            complete()
            return
        }
        var uniforms = Uniforms(params: SIMD4(t, ease(1.92, 2.2, t), ease(2.15, 2.62, t), ease(2.68, 3.16, t)),
                                title: SIMD4(-510, -454, 36 / 124, 0))
        func encoder(_ target: MTLTexture, _ pipeline: MTLRenderPipelineState) -> MTLRenderCommandEncoder? {
            let pass = MTLRenderPassDescriptor()
            pass.colorAttachments[0].texture = target
            pass.colorAttachments[0].loadAction = .clear
            pass.colorAttachments[0].storeAction = .store
            pass.colorAttachments[0].clearColor = MTLClearColorMake(0, 0, 0, 0)
            let result = command.makeRenderCommandEncoder(descriptor: pass)
            result?.setRenderPipelineState(pipeline)
            return result
        }
        let points = fluid.points(at: t)
        if let pass = encoder(field, bump) {
            points.withUnsafeBytes { bytes in
                if let base = bytes.baseAddress, let buffer = view.device?.makeBuffer(bytes: base, length: bytes.count) {
                    pass.setVertexBuffer(buffer, offset: 0, index: 0)
                    pass.drawPrimitives(type: .point, vertexStart: 0, vertexCount: points.count)
                }
            }
            pass.endEncoding()
        }
        if let pass = encoder(covered, cover) {
            pass.setFragmentTexture(field, index: 0); pass.setFragmentTexture(title, index: 1)
            pass.setFragmentBytes(&uniforms.params, length: MemoryLayout<SIMD4<Float>>.stride, index: 0)
            pass.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4); pass.endEncoding()
        }
        var source = covered
        for (a, b) in levels {
            if let pass = encoder(a, blur) {
                var d = SIMD2<Float>(1 / Float(a.width), 0)
                pass.setFragmentTexture(source, index: 0); pass.setFragmentBytes(&d, length: MemoryLayout<SIMD2<Float>>.stride, index: 0)
                pass.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4); pass.endEncoding()
            }
            if let pass = encoder(b, blur) {
                var d = SIMD2<Float>(0, 1 / Float(a.height))
                pass.setFragmentTexture(a, index: 0); pass.setFragmentBytes(&d, length: MemoryLayout<SIMD2<Float>>.stride, index: 0)
                pass.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4); pass.endEncoding()
            }
            source = b
        }
        if let pass = encoder(hill, height) {
            for (index, level) in levels.enumerated() { pass.setFragmentTexture(level.1, index: index) }
            pass.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4); pass.endEncoding()
        }
        if let pass = encoder(drawable.texture, metal) {
            pass.setFragmentTexture(field, index: 0); pass.setFragmentTexture(title, index: 1); pass.setFragmentTexture(hill, index: 2)
            pass.setFragmentBytes(&uniforms, length: MemoryLayout<Uniforms>.stride, index: 0)
            pass.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4); pass.endEncoding()
        }
        command.present(drawable)
        command.commit()
    }
}
