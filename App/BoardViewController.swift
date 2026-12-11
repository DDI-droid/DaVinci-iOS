import DaVinciBridge
import UIKit

/// Shows the board at the display's full rate: each UIKit update steps the board once and draws one frame after that
/// update's touches; while the Pencil is down it asks for iPadOS's low-latency mode for drawing apps, and then draws
/// after the Pencil samples that arrive mid-frame.
final class BoardViewController: UIViewController {
    private let opened: Result<BoardHost, Error>
    private let status = UILabel()
    private var touchInput: TouchInput?
    private var updateLink: UIUpdateLink?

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

    private var boardView: BoardView { view as! BoardView }

    override func loadView() {
        let boardView = BoardView(frame: .zero)
        if case .success(let host) = opened {
            boardView.use(gpu: host.gpu)
            touchInput = TouchInput(board: host.board, view: boardView)
        }
        boardView.pencilDown = { [weak self] down in self?.lowLatency(down) }
        view = boardView
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        guard case .success(let host) = opened else { return }
        host.board.setScreen(Float(view.bounds.width), Float(view.bounds.height), Float(view.traitCollection.displayScale))
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        status.font = .monospacedDigitSystemFont(ofSize: 13, weight: .medium)
        status.textColor = UIColor(white: 0.3, alpha: 0.75)
        status.numberOfLines = 0
        status.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(status)
        NSLayoutConstraint.activate([
            status.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor, constant: 16),
            status.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 12),
        ])
    }

    /// The link follows the screen the view is on, which is known once it appears.
    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        if updateLink == nil, let screen = view.window?.windowScene?.screen { updateLink = makeUpdateLink(on: screen) }
    }

    /// The display's full rate, continuously, with one frame per update drawn after the touches it delivers.
    private func makeUpdateLink(on screen: UIScreen) -> UIUpdateLink {
        let link = UIUpdateLink(view: view)
        link.addAction(to: .afterEventDispatch) { [weak self] _, info in
            if !info.isLowLatencyEventDispatchConfirmed { self?.frame() }
        }
        link.addAction(to: .afterLowLatencyEventDispatch) { [weak self] _, _ in self?.frame() }
        let fastest = Float(screen.maximumFramesPerSecond)
        link.preferredFrameRateRange = CAFrameRateRange(minimum: fastest, maximum: fastest, preferred: fastest)
        link.requiresContinuousUpdates = true
        link.isEnabled = true
        return link
    }

    private func lowLatency(_ on: Bool) {
        updateLink?.wantsLowLatencyEventDispatch = on
        updateLink?.wantsImmediatePresentation = on
    }

    private func frame() {
        switch opened {
        case .success(let host):
            host.displayTick()
            if host.gpu != nil, let drawable = boardView.metalLayer.nextDrawable() { host.draw(drawable) }
            status.text = BoardViewController.describe(host)
        case .failure(let error):
            status.text = "board not opened: \(error)"
        }
    }

    private static func describe(_ host: BoardHost) -> String {
        let board = host.board
        let link = board.suspended() ? "suspended" : board.joined() ? "joined" : board.online() ? "joining" : "offline"
        let state = "device \(board.device()) · \(link) · \(board.elementCount()) elements · board step \(board.boardStep())"
        let problem = host.renderProblem
        return problem.isEmpty ? state : state + "\n" + problem
    }
}
