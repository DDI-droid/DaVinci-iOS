import UIKit

/// Shows the board, stepped and drawn once per display update, and a small menu for its link to the main node.
final class BoardViewController: UIViewController {
    static let unpaired = "Open the pairing link your main node prints, or scan its QR code with the camera."

    private let opened: Pairing.Opened?
    private let pair: @MainActor (PairingLink) -> Void
    private let status = UIButton(type: .system)
    private var touchInput: TouchInput?
    private(set) var palette: Palette?
    private var frameLink: FrameLink?

    /// `opened` is nil while this iPad is not paired.
    init(opened: Pairing.Opened?, pair: @escaping @MainActor (PairingLink) -> Void) {
        self.opened = opened
        self.pair = pair
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("BoardViewController is made in code") }

    override var prefersStatusBarHidden: Bool { true }
    override var prefersHomeIndicatorAutoHidden: Bool { true }
    /// The core's escape gesture swipes in from the left edge, so iPadOS's own gestures there wait, as in Moonlight.
    override var preferredScreenEdgesDeferringSystemGestures: UIRectEdge { .left }

    private var host: BoardHost? { try? opened?.get() }
    private var boardView: BoardView { view as! BoardView }

    override func loadView() {
        let boardView = BoardView(frame: .zero)
        boardView.backgroundColor = .white
        if let host {
            boardView.use(gpu: host.gpu)
            let board = host.board
            touchInput = TouchInput(board: board, view: boardView)
            touchInput?.pencilAsked = { [weak self] in self?.palette?.show() }
            palette = Palette(view: boardView) { tool in tool.use(on: board) }
            boardView.touched = { [weak self] in self?.palette?.hide() }
        }
        boardView.pencilDown = { [weak self] down in self?.frameLink?.lowLatency = down }
        view = boardView
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        var look = UIButton.Configuration.plain()
        look.image = UIImage(systemName: "ellipsis.circle")
        look.imagePadding = 8
        look.baseForegroundColor = UIColor(white: 0.3, alpha: 0.75)
        look.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { text in
            var text = text
            text.font = .monospacedDigitSystemFont(ofSize: 13, weight: .medium)
            return text
        }
        status.configuration = look
        status.contentHorizontalAlignment = .leading
        let tools = UIAction(title: "Tools", image: UIImage(systemName: "pencil.tip.crop.circle")) { [weak self] _ in self?.palette?.show() }
        let link = UIAction(title: "Pair with link…", image: UIImage(systemName: "link")) { [weak self] _ in self?.askForLink() }
        status.menu = UIMenu(children: host == nil ? [link] : [tools, link])
        status.showsMenuAsPrimaryAction = true
        status.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(status)
        let back = UIButton(type: .system)
        back.setImage(UIImage(systemName: "chevron.left"), for: .normal)
        back.backgroundColor = .systemBackground
        back.layer.cornerRadius = 22
        back.accessibilityLabel = "Back to boards"
        back.addTarget(self, action: #selector(backToBoards), for: .touchUpInside)
        back.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(back)
        let safe = view.safeAreaLayoutGuide
        NSLayoutConstraint.activate([
            back.leadingAnchor.constraint(equalTo: safe.leadingAnchor, constant: 8),
            back.topAnchor.constraint(equalTo: safe.topAnchor, constant: 8),
            back.widthAnchor.constraint(equalToConstant: 44),
            back.heightAnchor.constraint(equalToConstant: 44),
            status.leadingAnchor.constraint(equalTo: back.trailingAnchor, constant: 8),
            status.trailingAnchor.constraint(lessThanOrEqualTo: safe.trailingAnchor, constant: -8),
            status.topAnchor.constraint(equalTo: safe.topAnchor, constant: 8),
        ])
        say(statusText)
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        guard let screen = view.window?.windowScene?.screen else { return }
        host?.board.setScreen(Float(view.bounds.width), Float(view.bounds.height), Float(view.traitCollection.displayScale),
                              Float(screen.maximumFramesPerSecond))
    }

    /// The link follows the screen the view is on, which is known once it appears.
    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        guard frameLink == nil, host != nil, let screen = view.window?.windowScene?.screen else { return }
        frameLink = FrameLink(view: view, screen: screen) { [weak self] in self?.frame() }
        palette?.show()
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        frameLink?.stop()
        frameLink = nil
        palette?.hide()
    }

    private func frame() {
        guard let host, host.foreground else { return }
        host.displayTick { boardView.metalLayer.nextDrawable() }
        say(statusText)
    }

    var statusText: String {
        switch opened {
        case nil: return BoardViewController.unpaired
        case .failure(let error)?: return "The board did not open: \(error)"
        case .success(let host)?:
            let link = host.board.notPaired() ? ""
                : host.board.selecting() ? "opening the board · still trying"
                : host.board.joined() ? "joined"
                : host.board.hasBoard() ? "not connected · changes wait here while the app is open"
                : !host.board.reached() ? "no board yet · connecting to the main node"
                : host.problem.isEmpty ? "no board yet · the main node is opening the board" : "no board yet"
            return [link, host.problem, host.renderProblem].filter { !$0.isEmpty }.joined(separator: "\n")
        }
    }

    @objc private func backToBoards() { dismiss(animated: true) }

    private func say(_ text: String) {
        if status.configuration?.title != text { status.configuration?.title = text }
    }

    func askForLink() {
        let asking = PasteLinkViewController { [weak self] text in
            self?.dismiss(animated: true) { self?.pair(withText: text) }
        }
        asking.popoverPresentationController?.sourceItem = status
        present(asking, animated: true)
    }

    func pair(withText text: String) {
        if let link = PairingLink(text) { return pair(link) }
        let alert = UIAlertController(title: "Not a pairing link", message: "It starts with davinci://join and holds the main node's address and key.", preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "OK", style: .default))
        present(alert, animated: true)
    }
}
