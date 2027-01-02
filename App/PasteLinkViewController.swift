import UIKit

/// Asks for the main node's pairing link with iPadOS's own paste button: without a text field no keyboard comes up, and
/// iPadOS doesn't ask whether the app may paste. The button stays dimmed until what was copied is text or a link.
final class PasteLinkViewController: UIViewController {
    static let button = "paste-link"
    static let width: CGFloat = 320
    static let margin: CGFloat = 20

    private let pasted: @MainActor (String) -> Void

    init(pasted: @escaping @MainActor (String) -> Void) {
        self.pasted = pasted
        super.init(nibName: nil, bundle: nil)
        modalPresentationStyle = .popover
        let accepted = UIPasteConfiguration(forAccepting: String.self)
        accepted.addTypeIdentifiers(forAccepting: URL.self)
        pasteConfiguration = accepted
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("PasteLinkViewController is made in code") }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground
        let title = UILabel()
        title.text = "Pair a cluster"
        title.font = .preferredFont(forTextStyle: .headline)
        title.textAlignment = .center
        let how = UILabel()
        how.text = "On the main node, run davinci-node pair. Scan its QR code, or copy its link and paste it here."
        how.font = .preferredFont(forTextStyle: .subheadline)
        how.textColor = .secondaryLabel
        how.textAlignment = .center
        how.numberOfLines = 0
        let paste = UIPasteControl(configuration: UIPasteControl.Configuration())
        paste.target = self
        paste.accessibilityIdentifier = PasteLinkViewController.button
        let scan = UIButton(type: .system)
        scan.setTitle("Scan QR code", for: .normal)
        scan.addTarget(self, action: #selector(scanCode), for: .touchUpInside)

        let stack = UIStackView(arrangedSubviews: [title, how, scan, paste])
        stack.axis = .vertical
        stack.spacing = 8
        stack.setCustomSpacing(PasteLinkViewController.margin, after: how)
        stack.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(stack)
        let safe = view.safeAreaLayoutGuide, margin = PasteLinkViewController.margin
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: safe.topAnchor, constant: margin),
            stack.leadingAnchor.constraint(equalTo: safe.leadingAnchor, constant: margin),
            stack.trailingAnchor.constraint(equalTo: safe.trailingAnchor, constant: -margin),
            paste.heightAnchor.constraint(equalToConstant: 44),
        ])
        let inside = stack.systemLayoutSizeFitting(CGSize(width: PasteLinkViewController.width - 2 * margin, height: 0),
                                                   withHorizontalFittingPriority: .required, verticalFittingPriority: .fittingSizeLevel)
        preferredContentSize = CGSize(width: PasteLinkViewController.width, height: inside.height + 2 * margin)
    }

    @objc private func scanCode() {
        guard let reason = Bundle.main.object(forInfoDictionaryKey: "NSCameraUsageDescription") as? String, !reason.isEmpty else {
            let alert = UIAlertController(title: "Camera unavailable", message: "Use the paste button, or scan the code with the iPad Camera.", preferredStyle: .alert)
            alert.addAction(UIAlertAction(title: "OK", style: .default))
            present(alert, animated: true)
            return
        }
        let scanner = PairingScannerViewController(found: pasted)
        scanner.modalPresentationStyle = .fullScreen
        present(scanner, animated: true)
    }

    override func paste(itemProviders: [NSItemProvider]) {
        guard let copied = itemProviders.first else { return }
        let taken = self.pasted
        if copied.canLoadObject(ofClass: String.self) {
            _ = copied.loadObject(ofClass: String.self) { text, _ in
                Task { @MainActor in taken(text ?? "") }
            }
        } else {
            _ = copied.loadObject(ofClass: URL.self) { link, _ in
                Task { @MainActor in taken(link?.absoluteString ?? "") }
            }
        }
    }
}
