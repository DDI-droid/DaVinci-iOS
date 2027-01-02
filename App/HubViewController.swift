import UIKit

/// The paired cluster and its boards are ordinary app screens, outside the board's world.
final class HubViewController: UIViewController {
    private let opened: Pairing.Opened?
    private var clusters: [SavedCluster]
    private let remember: @MainActor (SavedCluster) throws -> Void
    private let select: @MainActor (MainNode) -> Void
    private let pair: @MainActor (PairingLink) -> Void
    private let heading = UILabel()
    private let content = UIStackView()
    private let footer = UIButton(type: .system)
    private let back = UIButton(type: .system)
    private let clusterButton = UIButton(type: .system)
    private let message = UILabel()
    private var displayLink: FrameLink?
    private var inCluster = false
    private var names: [String] = []
    private var ids: [UInt64] = []
    private var devices: [ClusterDevice] = []
    private weak var devicesView: ClusterView?
    private var lastProblem = ""
    private var wasReached = false

    private var host: BoardHost? { try? opened?.get() }

    init(opened: Pairing.Opened?, clusters: [SavedCluster], enterCluster: Bool = false,
         remember: @escaping @MainActor (SavedCluster) throws -> Void,
         select: @escaping @MainActor (MainNode) -> Void, pair: @escaping @MainActor (PairingLink) -> Void) {
        self.opened = opened
        var known = clusters
        if let node = (try? opened?.get())?.node, !known.contains(where: { $0.node?.key == node.key }) {
            known.append(SavedCluster(endpoint: node.endpoint, name: "", boardNames: []))
        }
        self.clusters = known
        self.inCluster = enterCluster
        self.remember = remember
        self.select = select
        self.pair = pair
        super.init(nibName: nil, bundle: nil)
        overrideUserInterfaceStyle = .light
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("HubViewController is made in code") }

    override var prefersStatusBarHidden: Bool { true }

    override func loadView() {
        view = DottedView(frame: .zero)
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        heading.font = .systemFont(ofSize: 32, weight: .semibold)
        back.setImage(UIImage(systemName: "chevron.left"), for: .normal)
        back.addTarget(self, action: #selector(showHub), for: .touchUpInside)
        back.backgroundColor = .white
        back.tintColor = .label
        back.layer.cornerRadius = 22
        clusterButton.setTitle("View cluster devices", for: .normal)
        clusterButton.setImage(UIImage(systemName: "arrow.triangle.2.circlepath"), for: .normal)
        clusterButton.tintColor = .label
        clusterButton.backgroundColor = .white
        clusterButton.layer.cornerRadius = 22
        clusterButton.titleLabel?.font = .systemFont(ofSize: 14)
        clusterButton.addTarget(self, action: #selector(showDevices), for: .touchUpInside)
        content.axis = .vertical
        content.spacing = 40
        message.numberOfLines = 0
        message.textColor = .secondaryLabel
        message.font = .systemFont(ofSize: 15)
        footer.backgroundColor = .white
        footer.tintColor = .label
        footer.layer.cornerRadius = 25
        footer.layer.shadowColor = UIColor.black.cgColor
        footer.layer.shadowOpacity = 0.12
        footer.layer.shadowRadius = 12
        footer.layer.shadowOffset = CGSize(width: 0, height: 4)
        footer.titleLabel?.font = .systemFont(ofSize: 16, weight: .semibold)
        footer.addTarget(self, action: #selector(footerTapped), for: .touchUpInside)
        let scroll = UIScrollView()
        [heading, back, clusterButton, scroll, footer, message].forEach { $0.translatesAutoresizingMaskIntoConstraints = false; view.addSubview($0) }
        content.translatesAutoresizingMaskIntoConstraints = false
        scroll.addSubview(content)
        let safe = view.safeAreaLayoutGuide
        NSLayoutConstraint.activate([
            back.leadingAnchor.constraint(equalTo: safe.leadingAnchor, constant: 36),
            back.topAnchor.constraint(equalTo: safe.topAnchor, constant: 34),
            back.widthAnchor.constraint(equalToConstant: 44), back.heightAnchor.constraint(equalToConstant: 44),
            heading.leadingAnchor.constraint(equalTo: back.trailingAnchor, constant: 14),
            heading.centerYAnchor.constraint(equalTo: back.centerYAnchor),
            clusterButton.trailingAnchor.constraint(equalTo: safe.trailingAnchor, constant: -48),
            clusterButton.centerYAnchor.constraint(equalTo: back.centerYAnchor),
            clusterButton.widthAnchor.constraint(equalToConstant: 190), clusterButton.heightAnchor.constraint(equalToConstant: 44),
            scroll.topAnchor.constraint(equalTo: heading.bottomAnchor, constant: 46),
            scroll.leadingAnchor.constraint(equalTo: safe.leadingAnchor, constant: 48),
            scroll.trailingAnchor.constraint(equalTo: safe.trailingAnchor, constant: -48),
            scroll.bottomAnchor.constraint(equalTo: footer.topAnchor, constant: -22),
            content.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor),
            content.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor),
            content.leadingAnchor.constraint(equalTo: scroll.contentLayoutGuide.leadingAnchor),
            content.trailingAnchor.constraint(equalTo: scroll.contentLayoutGuide.trailingAnchor),
            content.widthAnchor.constraint(equalTo: scroll.frameLayoutGuide.widthAnchor),
            footer.centerXAnchor.constraint(equalTo: safe.centerXAnchor),
            footer.bottomAnchor.constraint(equalTo: safe.bottomAnchor, constant: -36),
            footer.heightAnchor.constraint(equalToConstant: 50), footer.widthAnchor.constraint(greaterThanOrEqualToConstant: 170),
            message.leadingAnchor.constraint(equalTo: safe.leadingAnchor, constant: 48),
            message.bottomAnchor.constraint(equalTo: footer.topAnchor, constant: -8),
            message.trailingAnchor.constraint(lessThanOrEqualTo: footer.leadingAnchor, constant: -12),
        ])
        refresh()
        if inCluster { host?.board.listBoards() }
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        guard displayLink == nil else { return }
        displayLink = FrameLink(view: view, screen: view.window?.windowScene?.screen ?? .main) { [weak self] in self?.tick() }
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        displayLink?.stop()
        displayLink = nil
    }

    private func tick() {
        guard let host else { return }
        host.displayTick()
        let count = host.board.boardCount()
        let nextIDs = (0..<count).map { host.board.boardId($0) }
        let nextNames = (0..<count).map { String(host.board.boardName($0)) }
        let connected = host.board.clusterConnected()
        let nextDevices = (0..<host.board.machineCount()).map { index in
            let kind = host.board.machineKind(index)
            return ClusterDevice(key: String(host.board.machineKey(index)), name: String(host.board.machineName(index)),
                kind: kind == 1 ? "iPad" : kind == 2 ? "Node" : "Device", isMain: host.board.machineMain(index),
                reachable: connected && host.board.machineConnected(index), since: host.board.machineSince(index),
                boards: (0..<host.board.machineBoardCount(index)).map { host.board.machineBoard(index, $0) })
        }
        if connected, let main = nextDevices.first(where: \.isMain),
           let index = clusters.firstIndex(where: { $0.node?.key == host.node.key }) {
            let updated = SavedCluster(endpoint: host.node.endpoint, name: main.name, boardNames: nextNames)
            if clusters[index] != updated {
                do { try remember(updated); clusters[index] = updated }
                catch { message.text = "Could not save cluster details: \(error.localizedDescription)" }
            }
        }
        let problem = host.problem
        let reached = host.board.reached()
        if ids != nextIDs || names != nextNames || devices != nextDevices || lastProblem != problem || wasReached != reached {
            ids = nextIDs
            names = nextNames
            devices = nextDevices
            devicesView?.update(devices: nextDevices)
            lastProblem = problem
            wasReached = reached
            refresh()
        }
    }

    private func refresh() {
        guard isViewLoaded else { return }
        content.arrangedSubviews.forEach { content.removeArrangedSubview($0); $0.removeFromSuperview() }
        let clusterName = clusters.first(where: { $0.node?.key == host?.node.key })?.name ?? ""
        heading.text = inCluster ? (clusterName.isEmpty ? "Cluster" : clusterName) : "DaVinci Engine"
        back.isHidden = !inCluster
        clusterButton.isHidden = !inCluster
        footer.setTitle(inCluster ? "+  New board" : "Pair a cluster", for: .normal)
        message.text = lastProblem
        if inCluster {
            if ids.isEmpty {
                let label = UILabel()
                label.text = host?.board.reached() == true ? "No boards yet" : "Connecting to the cluster…"
                label.font = .systemFont(ofSize: 24, weight: .semibold)
                content.addArrangedSubview(label)
            }
            for start in stride(from: 0, to: ids.count, by: 2) {
                let row = UIStackView()
                row.axis = .horizontal
                row.distribution = .fillEqually
                row.spacing = 24
                for index in start..<min(start + 2, ids.count) {
                    let button = tile(title: names[index].isEmpty ? "Untitled" : names[index], subtitle: "Board", pile: [], dots: [], action: #selector(openBoard(_:)))
                    button.tag = index
                    row.addArrangedSubview(button)
                }
                if row.arrangedSubviews.count == 1 { row.addArrangedSubview(UIView()) }
                content.addArrangedSubview(row)
            }
        } else if !clusters.isEmpty {
            for start in stride(from: 0, to: clusters.count, by: 3) {
                let row = UIStackView()
                row.axis = .horizontal
                row.distribution = .fillEqually
                row.spacing = 36
                for index in start..<min(start + 3, clusters.count) {
                    let cluster = clusters[index]
                    guard let node = cluster.node else { row.addArrangedSubview(UIView()); continue }
                    let active = node.key == host?.node.key
                    let status = active ? (host?.board.reached() == true ? "Reachable" : "Connecting") : "Not connected"
                    let title = cluster.name.isEmpty ? (clusters.count == 1 ? "Cluster" : "Cluster \(index + 1)") : cluster.name
                    let button = tile(title: title, subtitle: status, pile: cluster.boardNames,
                                      dots: active ? devices.map(\.reachable) : [], action: #selector(chooseCluster(_:)))
                    button.accessibilityLabel = (button.accessibilityLabel ?? title) + ", Cluster"
                    button.tag = index
                    row.addArrangedSubview(button)
                }
                while row.arrangedSubviews.count < 3 { row.addArrangedSubview(UIView()) }
                content.addArrangedSubview(row)
            }
        } else {
            let label = UILabel()
            label.text = "Pair your first cluster to see its boards here."
            label.numberOfLines = 0
            label.textColor = .secondaryLabel
            content.addArrangedSubview(label)
        }
    }

    private func tile(title: String, subtitle: String, pile: [String], dots: [Bool], action: Selector) -> UIButton {
        let button = UIButton(type: .custom)
        button.accessibilityLabel = ([title, subtitle] + pile).joined(separator: ", ")
        button.addTarget(self, action: action, for: .touchUpInside)
        let preview = UIView()
        preview.backgroundColor = .white
        preview.layer.cornerRadius = 4
        preview.layer.borderWidth = 1
        preview.layer.borderColor = UIColor(white: 0.82, alpha: 1).cgColor
        preview.layer.shadowColor = UIColor.black.cgColor
        preview.layer.shadowOpacity = 0.12
        preview.layer.shadowRadius = 5
        preview.layer.shadowOffset = CGSize(width: 0, height: 3)
        let name = UILabel()
        name.text = title
        name.font = .systemFont(ofSize: 20, weight: .semibold)
        let detail = UILabel()
        detail.text = ([subtitle] + pile).joined(separator: " · ")
        detail.font = .systemFont(ofSize: 12)
        detail.textColor = .secondaryLabel
        detail.numberOfLines = 2
        let lights = UIStackView()
        lights.axis = .horizontal
        lights.spacing = 5
        for reachable in dots {
            let dot = UIView()
            dot.backgroundColor = reachable ? .systemGreen : .systemRed
            dot.layer.cornerRadius = 3
            dot.widthAnchor.constraint(equalToConstant: 6).isActive = true
            dot.heightAnchor.constraint(equalToConstant: 6).isActive = true
            lights.addArrangedSubview(dot)
        }
        [preview, name, detail, lights].forEach { $0.translatesAutoresizingMaskIntoConstraints = false; $0.isUserInteractionEnabled = false; button.addSubview($0) }
        for index in 0..<max(0, min(pile.count, 3) - 1) {
            let depth = index + 1
            let sheet = UIView()
            sheet.backgroundColor = .white
            sheet.layer.borderWidth = 1
            sheet.layer.borderColor = UIColor(white: 0.82, alpha: 1).cgColor
            sheet.layer.cornerRadius = 4
            sheet.translatesAutoresizingMaskIntoConstraints = false
            sheet.isUserInteractionEnabled = false
            button.insertSubview(sheet, belowSubview: preview)
            NSLayoutConstraint.activate([
                sheet.leadingAnchor.constraint(equalTo: preview.leadingAnchor, constant: CGFloat(depth * 4)),
                sheet.trailingAnchor.constraint(equalTo: preview.trailingAnchor, constant: CGFloat(depth * 4)),
                sheet.topAnchor.constraint(equalTo: preview.topAnchor, constant: CGFloat(-depth * 4)),
                sheet.bottomAnchor.constraint(equalTo: preview.bottomAnchor, constant: CGFloat(-depth * 4)),
            ])
        }
        NSLayoutConstraint.activate([
            preview.leadingAnchor.constraint(equalTo: button.leadingAnchor), preview.trailingAnchor.constraint(equalTo: button.trailingAnchor),
            preview.topAnchor.constraint(equalTo: button.topAnchor), preview.heightAnchor.constraint(equalTo: preview.widthAnchor, multiplier: 0.75),
            name.topAnchor.constraint(equalTo: preview.bottomAnchor, constant: 18), name.leadingAnchor.constraint(equalTo: button.leadingAnchor),
            name.trailingAnchor.constraint(equalTo: button.trailingAnchor),
            detail.topAnchor.constraint(equalTo: name.bottomAnchor, constant: 4), detail.leadingAnchor.constraint(equalTo: button.leadingAnchor),
            detail.trailingAnchor.constraint(equalTo: button.trailingAnchor),
            lights.topAnchor.constraint(equalTo: detail.bottomAnchor, constant: 6), lights.leadingAnchor.constraint(equalTo: button.leadingAnchor),
            lights.bottomAnchor.constraint(equalTo: button.bottomAnchor),
        ])
        return button
    }

    @objc private func showDevices() {
        let devices = ClusterView(devices: self.devices)
        devicesView = devices
        devices.translatesAutoresizingMaskIntoConstraints = false
        devices.close = { [weak devices] in devices?.removeFromSuperview() }
        view.addSubview(devices)
        NSLayoutConstraint.activate([
            devices.leadingAnchor.constraint(equalTo: view.leadingAnchor), devices.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            devices.topAnchor.constraint(equalTo: view.topAnchor), devices.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
    }

    @objc private func showHub() { inCluster = false; refresh() }
    @objc private func chooseCluster(_ sender: UIButton) {
        guard clusters.indices.contains(sender.tag), let node = clusters[sender.tag].node else { return }
        if node.key == host?.node.key { showCluster() } else { select(node) }
    }
    @objc private func showCluster() { inCluster = true; host?.board.listBoards(); refresh() }

    @objc private func openBoard(_ sender: UIButton) {
        guard sender.tag < ids.count, let host else { return }
        host.board.openBoard(ids[sender.tag])
        presentBoard()
    }

    private func presentBoard() {
        let board = BoardViewController(opened: opened, pair: pair)
        board.modalPresentationStyle = .fullScreen
        present(board, animated: true)
    }

    @objc private func footerTapped() {
        if inCluster {
            host?.board.makeBoard()
            presentBoard()
        } else {
            askForLink()
        }
    }

    func askForLink() {
        let asking = PasteLinkViewController { [weak self] text in
            self?.dismiss(animated: true) { self?.pair(withText: text) }
        }
        asking.popoverPresentationController?.sourceItem = footer
        present(asking, animated: true)
    }

    private func pair(withText text: String) {
        if let link = PairingLink(text) { return pair(link) }
        let alert = UIAlertController(title: "Not a pairing link", message: "Copy the link printed by your main node.", preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "OK", style: .default))
        present(alert, animated: true)
    }
}

private final class DottedView: UIView {
    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = UIColor(white: 0.94, alpha: 1)
        isOpaque = true
    }

    required init?(coder: NSCoder) { fatalError("DottedView is made in code") }

    override func draw(_ rect: CGRect) {
        UIColor(white: 0.76, alpha: 0.55).setFill()
        for x in stride(from: CGFloat(12), through: bounds.width, by: 28) {
            for y in stride(from: CGFloat(12), through: bounds.height, by: 28) {
                UIBezierPath(ovalIn: CGRect(x: x, y: y, width: 1.5, height: 1.5)).fill()
            }
        }
    }
}
