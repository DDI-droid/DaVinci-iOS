import UIKit

/// A device from the main node's current cluster snapshot.
struct ClusterDevice: Equatable {
    let key: String
    let name: String
    let kind: String
    let isMain: Bool
    let reachable: Bool
    let since: Int64
    let boards: [UInt64]
}

/// A cluster's devices and the straight links between them. An empty list means the core has not supplied one.
final class ClusterView: UIView {
    private(set) var devices: [ClusterDevice]
    var close: (() -> Void)?
    private let graph: ClusterGraph
    private let info = UILabel()

    init(devices: [ClusterDevice]) {
        self.devices = devices
        graph = ClusterGraph(devices: devices)
        super.init(frame: .zero)
        backgroundColor = UIColor(white: 0.94, alpha: 1)
        let title = UILabel()
        title.text = "Cluster"
        title.font = .systemFont(ofSize: 32, weight: .semibold)
        let back = UIButton(type: .system)
        back.setImage(UIImage(systemName: "chevron.left"), for: .normal)
        back.accessibilityLabel = "Back to boards"
        back.addTarget(self, action: #selector(goBack), for: .touchUpInside)
        let info = self.info
        info.text = devices.isEmpty ? "The cluster's device list is not available yet." : "Tap a device for details."
        info.textColor = .secondaryLabel
        info.numberOfLines = 0
        let add = UIButton(type: .system)
        add.setTitle("Add a node", for: .normal)
        add.addAction(UIAction { _ in
            info.text = "On the main node, run davinci-node pair. On the new machine, run davinci-node --join '<pairing link>'."
        }, for: .touchUpInside)
        [title, back, graph, info, add].forEach { $0.translatesAutoresizingMaskIntoConstraints = false; addSubview($0) }
        let safe = safeAreaLayoutGuide
        NSLayoutConstraint.activate([
            back.leadingAnchor.constraint(equalTo: safe.leadingAnchor, constant: 36),
            back.topAnchor.constraint(equalTo: safe.topAnchor, constant: 34),
            back.widthAnchor.constraint(equalToConstant: 44), back.heightAnchor.constraint(equalToConstant: 44),
            title.leadingAnchor.constraint(equalTo: back.trailingAnchor, constant: 14), title.centerYAnchor.constraint(equalTo: back.centerYAnchor),
            graph.leadingAnchor.constraint(equalTo: safe.leadingAnchor, constant: 48), graph.trailingAnchor.constraint(equalTo: safe.trailingAnchor, constant: -48),
            graph.topAnchor.constraint(equalTo: title.bottomAnchor, constant: 30), graph.bottomAnchor.constraint(equalTo: info.topAnchor, constant: -16),
            info.leadingAnchor.constraint(equalTo: graph.leadingAnchor), info.trailingAnchor.constraint(equalTo: graph.trailingAnchor),
            info.bottomAnchor.constraint(equalTo: add.topAnchor, constant: -16),
            add.centerXAnchor.constraint(equalTo: safe.centerXAnchor), add.bottomAnchor.constraint(equalTo: safe.bottomAnchor, constant: -36),
            add.heightAnchor.constraint(equalToConstant: 44),
        ])
        graph.selected = { device in
            let since = device.since > 0 ? " · since \(Date(timeIntervalSince1970: TimeInterval(device.since) / 1000).formatted())" : ""
            info.text = "\(device.name) · \(device.kind)\(device.isMain ? " · Main node" : "") · \(device.reachable ? "Reachable" : "Unreachable")\(since) · \(device.boards.count) boards"
        }
    }

    func update(devices: [ClusterDevice]) {
        self.devices = devices
        graph.devices = devices
        info.text = devices.isEmpty ? "The cluster's device list is not available yet." : "Tap a device for details."
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("ClusterView is made in code") }
    @objc private func goBack() { close?() }
}

private final class ClusterGraph: UIView {
    var devices: [ClusterDevice] { didSet { setNeedsLayout() } }
    var selected: ((ClusterDevice) -> Void)?
    private var centers: [CGPoint] = []

    init(devices: [ClusterDevice]) {
        self.devices = devices
        super.init(frame: .zero)
        backgroundColor = .clear
        isAccessibilityElement = false
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("ClusterGraph is made in code") }

    override func layoutSubviews() {
        super.layoutSubviews()
        let middle = CGPoint(x: bounds.midX, y: bounds.midY)
        let main = devices.firstIndex(where: \.isMain) ?? 0
        let radius = max(0, min(bounds.width, bounds.height) * 0.32)
        let others = max(1, devices.count - 1)
        var index = 0
        centers = devices.indices.map { i in
            if i == main { return middle }
            defer { index += 1 }
            let angle = CGFloat(index) * 2 * .pi / CGFloat(others) - .pi / 2
            return CGPoint(x: middle.x + radius * cos(angle), y: middle.y + radius * sin(angle))
        }
        setNeedsDisplay()
    }

    override func draw(_ rect: CGRect) {
        guard !centers.isEmpty else { return }
        let main = devices.firstIndex(where: \.isMain) ?? 0
        UIColor(white: 0.65, alpha: 1).setStroke()
        for i in centers.indices where i != main {
            let line = UIBezierPath()
            line.move(to: centers[main]); line.addLine(to: centers[i]); line.lineWidth = 1.5; line.stroke()
        }
        for i in centers.indices {
            let point = centers[i]
            let disk = UIBezierPath(ovalIn: CGRect(x: point.x - 32, y: point.y - 32, width: 64, height: 64))
            (devices[i].reachable ? UIColor.label : UIColor.systemGray3).setFill()
            disk.fill()
            let dot = UIBezierPath(ovalIn: CGRect(x: point.x + 21, y: point.y + 21, width: 12, height: 12))
            (devices[i].reachable ? UIColor.systemGreen : UIColor.systemRed).setFill()
            dot.fill()
            let name = devices[i].name as NSString
            let attributes: [NSAttributedString.Key: Any] = [.font: UIFont.systemFont(ofSize: 14, weight: .medium), .foregroundColor: UIColor.label]
            let size = name.size(withAttributes: attributes)
            name.draw(at: CGPoint(x: point.x - size.width / 2, y: point.y + 42), withAttributes: attributes)
        }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let point = touches.first?.location(in: self), let index = centers.indices.first(where: { hypot(centers[$0].x - point.x, centers[$0].y - point.y) < 44 }) else { return }
        selected?(devices[index])
    }
}
