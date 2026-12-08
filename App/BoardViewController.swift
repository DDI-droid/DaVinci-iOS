import DaVinciBridge
import MetalKit
import UIKit

final class BoardViewController: UIViewController, MTKViewDelegate {
    private let opened: Result<BoardHost, Error>
    private let status = UILabel()
    private var queue: MTLCommandQueue?
    private var touchInput: TouchInput?

    init(opened: Result<BoardHost, Error>) {
        self.opened = opened
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("BoardViewController is made in code") }

    override var prefersStatusBarHidden: Bool { true }
    override var prefersHomeIndicatorAutoHidden: Bool { true }
    /// The core's escape gesture swipes in from the left edge, so iPadOS's own gestures there wait, as in Moonlight.
    override var preferredScreenEdgesDeferringSystemGestures: UIRectEdge { .left }

    override func loadView() {
        let device = MTLCreateSystemDefaultDevice()
        let metalView = BoardView(frame: .zero, device: device)
        metalView.colorPixelFormat = .bgra8Unorm
        metalView.clearColor = MTLClearColor(red: 0.07, green: 0.07, blue: 0.08, alpha: 1)
        metalView.preferredFramesPerSecond = 120
        metalView.delegate = self
        queue = device?.makeCommandQueue()
        if case .success(let host) = opened { touchInput = TouchInput(board: host.board, view: metalView) }
        view = metalView
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        guard case .success(let host) = opened else { return }
        host.board.setScreen(Float(view.bounds.width), Float(view.bounds.height), Float(view.contentScaleFactor))
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        status.font = .monospacedDigitSystemFont(ofSize: 13, weight: .medium)
        status.textColor = UIColor(white: 1, alpha: 0.75)
        status.numberOfLines = 0
        status.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(status)
        NSLayoutConstraint.activate([
            status.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor, constant: 16),
            status.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 12),
        ])
    }

    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}

    func draw(in view: MTKView) {
        switch opened {
        case .success(let host):
            host.displayTick()
            status.text = BoardViewController.describe(host.board)
        case .failure(let error):
            status.text = "board not opened: \(error)"
        }
        guard let pass = view.currentRenderPassDescriptor,
              let drawable = view.currentDrawable,
              let commands = queue?.makeCommandBuffer(),
              let encoder = commands.makeRenderCommandEncoder(descriptor: pass)
        else { return }
        encoder.endEncoding()
        commands.present(drawable)
        commands.commit()
        if case .success(let host) = opened { host.frameShown() }
    }

    private static func describe(_ board: dvb.Board) -> String {
        let link = board.suspended() ? "suspended" : board.joined() ? "joined" : board.online() ? "joining" : "offline"
        return "device \(board.device()) · \(link) · \(board.elementCount()) elements · board step \(board.boardStep())"
    }
}
