import UIKit

/// Shows the board at the display's full rate, stepping it once and drawing one frame per display update, with a small
/// menu that says how the link to the main node is and pairs with another one.
final class BoardViewController: UIViewController {
    static let unpaired = "Open the pairing link your main node prints, or scan its QR code with the camera."

    private let opened: Pairing.Opened?
    private let pair: @MainActor (MainNode) -> Void
    private let status = UIButton(type: .system)
    private var touchInput: TouchInput?
    private(set) var palette: Palette?
    private var frameLink: FrameLink?

    /// `opened` is nil while this iPad is not paired.
    init(opened: Pairing.Opened?, pair: @escaping @MainActor (MainNode) -> Void) {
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
        let pens = UIAction(title: "Pens and erasers", image: UIImage(systemName: "pencil.tip.crop.circle")) { [weak self] _ in self?.palette?.show() }
        let link = UIAction(title: "Pair with link…", image: UIImage(systemName: "link")) { [weak self] _ in self?.askForLink() }
        status.menu = UIMenu(children: host == nil ? [link] : [pens, link])
        status.showsMenuAsPrimaryAction = true
        status.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(status)
        let safe = view.safeAreaLayoutGuide
        NSLayoutConstraint.activate([
            status.leadingAnchor.constraint(equalTo: safe.leadingAnchor, constant: 8),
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
        host.displayTick()
        if host.gpu != nil, let drawable = boardView.metalLayer.nextDrawable() { host.draw(drawable) }
        say(statusText)
    }

    var statusText: String {
        switch opened {
        case nil: return BoardViewController.unpaired
        case .failure(let error)?: return "The board did not open: \(error)"
        case .success(let host)?:
            let link = host.board.joined() ? "joined · \(host.board.elementCount()) elements"
                : host.board.hasBoard() ? "not connected · changes wait here while the app is open"
                : "no board yet · connecting to the main node"
            return [link, host.problem, host.renderProblem].filter { !$0.isEmpty }.joined(separator: "\n")
        }
    }

    private func say(_ text: String) {
        if status.configuration?.title != text { status.configuration?.title = text }
    }

    private func askForLink() {
        let alert = UIAlertController(title: "Pair with link", message: "Paste the link your main node prints.", preferredStyle: .alert)
        alert.addTextField { field in
            field.placeholder = "davinci://join?…"
            field.keyboardType = .URL
            field.autocapitalizationType = .none
            field.autocorrectionType = .no
        }
        alert.addAction(UIAlertAction(title: "Cancel", style: .cancel))
        alert.addAction(UIAlertAction(title: "Pair", style: .default) { [weak self, weak alert] _ in self?.pair(withText: alert?.textFields?.first?.text ?? "") })
        present(alert, animated: true)
    }

    func pair(withText text: String) {
        if let node = MainNode(text) { return pair(node) }
        let alert = UIAlertController(title: "Not a pairing link", message: "It starts with davinci://join and holds the main node's address and key.", preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "OK", style: .default))
        present(alert, animated: true)
    }
}
