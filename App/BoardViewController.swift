import DaVinciBridge
import MetalKit
import UIKit

final class BoardViewController: UIViewController, MTKViewDelegate {
    private let core: dvb.Core = dvb.Core.create(1000, 1 << 30)
    private let status = UILabel()
    private var queue: MTLCommandQueue?

    override var prefersStatusBarHidden: Bool { true }
    override var prefersHomeIndicatorAutoHidden: Bool { true }

    override func loadView() {
        let device = MTLCreateSystemDefaultDevice()
        let metalView = MTKView(frame: .zero, device: device)
        metalView.colorPixelFormat = .bgra8Unorm
        metalView.clearColor = MTLClearColor(red: 0.07, green: 0.07, blue: 0.08, alpha: 1)
        metalView.preferredFramesPerSecond = 120
        metalView.delegate = self
        queue = device?.makeCommandQueue()
        view = metalView
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        status.font = .monospacedDigitSystemFont(ofSize: 13, weight: .medium)
        status.textColor = UIColor(white: 1, alpha: 0.75)
        status.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(status)
        NSLayoutConstraint.activate([
            status.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor, constant: 16),
            status.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 12),
        ])
    }

    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}

    func draw(in view: MTKView) {
        core.step()
        status.text = "core: \(core.elementCount()) elements, step \(core.stepNumber())"
        guard let pass = view.currentRenderPassDescriptor,
              let drawable = view.currentDrawable,
              let commands = queue?.makeCommandBuffer(),
              let encoder = commands.makeRenderCommandEncoder(descriptor: pass)
        else { return }
        encoder.endEncoding()
        commands.present(drawable)
        commands.commit()
    }
}
