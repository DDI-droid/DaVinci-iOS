import UIKit
import AVFoundation

/// Scans a main node's pairing QR code without a keyboard or text field.
final class PairingScannerViewController: UIViewController, AVCaptureMetadataOutputObjectsDelegate {
    private let found: @MainActor (String) -> Void
    private let session = AVCaptureSession()
    private let cameraQueue = DispatchQueue(label: "davinci.pairing.camera")
    private var preview: AVCaptureVideoPreviewLayer?
    private var delivered = false

    init(found: @escaping @MainActor (String) -> Void) {
        self.found = found
        super.init(nibName: nil, bundle: nil)
        overrideUserInterfaceStyle = .light
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("PairingScannerViewController is made in code") }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black
        let cancel = UIButton(type: .system)
        cancel.setTitle("Cancel", for: .normal)
        cancel.tintColor = .white
        cancel.addTarget(self, action: #selector(close), for: .touchUpInside)
        let instruction = UILabel()
        instruction.text = "Point the camera at the pairing code on the main node."
        instruction.textColor = .white
        instruction.textAlignment = .center
        instruction.numberOfLines = 0
        [cancel, instruction].forEach { $0.translatesAutoresizingMaskIntoConstraints = false; view.addSubview($0) }
        NSLayoutConstraint.activate([
            cancel.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor, constant: 24),
            cancel.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 16),
            cancel.widthAnchor.constraint(greaterThanOrEqualToConstant: 64), cancel.heightAnchor.constraint(equalToConstant: 44),
            instruction.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor, constant: 24),
            instruction.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor, constant: -24),
            instruction.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -36),
        ])
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized: startCamera()
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .video) { [weak self] allowed in
                Task { @MainActor in
                    guard let self, self.viewIfLoaded?.window != nil else { return }
                    if allowed { self.startCamera() } else { self.unavailable() }
                }
            }
        default: unavailable()
        }
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        preview?.frame = view.bounds
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        let session = self.session
        cameraQueue.async { if session.isRunning { session.stopRunning() } }
    }

    private func startCamera() {
        guard preview == nil, let camera = AVCaptureDevice.default(for: .video),
              let input = try? AVCaptureDeviceInput(device: camera), session.canAddInput(input) else { return unavailable() }
        session.addInput(input)
        let output = AVCaptureMetadataOutput()
        guard session.canAddOutput(output) else { return unavailable() }
        session.addOutput(output)
        guard output.availableMetadataObjectTypes.contains(.qr) else { return unavailable() }
        output.setMetadataObjectsDelegate(self, queue: .main)
        output.metadataObjectTypes = [.qr]
        let layer = AVCaptureVideoPreviewLayer(session: session)
        layer.videoGravity = .resizeAspectFill
        layer.frame = view.bounds
        view.layer.insertSublayer(layer, at: 0)
        preview = layer
        let session = self.session
        cameraQueue.async { session.startRunning() }
    }

    func metadataOutput(_ output: AVCaptureMetadataOutput, didOutput objects: [AVMetadataObject], from connection: AVCaptureConnection) {
        guard !delivered else { return }
        for case let code as AVMetadataMachineReadableCodeObject in objects {
            if let text = code.stringValue, accept(text) { return }
        }
    }

    @discardableResult
    func accept(_ text: String) -> Bool {
        guard !delivered, PairingLink(text) != nil else { return false }
        delivered = true
        found(text)
        return true
    }

    private func unavailable() {
        let alert = UIAlertController(title: "Camera unavailable", message: "Use the paste button, or scan the code with the iPad Camera.", preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "OK", style: .default) { [weak self] _ in self?.dismiss(animated: true) })
        present(alert, animated: true)
    }

    @objc private func close() { dismiss(animated: true) }
}
