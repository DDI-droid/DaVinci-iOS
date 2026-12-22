import Metal
import QuartzCore
import UIKit

/// The board's view: a Metal layer in the renderer's working space (16-bit float, linear Display P3), opaque since the
/// board's background is drawn first, presented with UIKit's update; it also takes the board's touches.
final class BoardView: UIView {
    static let drawables = 3

    var touchInput: TouchInput?
    /// Called when a contact goes down.
    var touched: (() -> Void)?
    /// Called when the first Pencil contact goes down and when the last one lifts.
    var pencilDown: ((Bool) -> Void)?
    private var pencils = 0

    override class var layerClass: AnyClass { CAMetalLayer.self }
    var metalLayer: CAMetalLayer { layer as! CAMetalLayer }

    override init(frame: CGRect) {
        super.init(frame: frame)
        let layer = metalLayer
        layer.pixelFormat = .rgba16Float
        layer.colorspace = CGColorSpace(name: CGColorSpace.extendedLinearDisplayP3)
        layer.isOpaque = true
        layer.framebufferOnly = true
        layer.maximumDrawableCount = BoardView.drawables
        layer.presentsWithTransaction = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("BoardView is made in code") }

    /// The palette shows while the board is the first responder.
    override var canBecomeFirstResponder: Bool { true }

    /// The GPU the board draws with (an id<MTLDevice>), so the layer's drawables are its textures.
    func use(gpu: UnsafeMutableRawPointer?) {
        guard let gpu else { return }
        metalLayer.device = Unmanaged<AnyObject>.fromOpaque(gpu).takeUnretainedValue() as? MTLDevice
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let scale = traitCollection.displayScale
        contentScaleFactor = scale
        metalLayer.drawableSize = CGSize(width: bounds.width * scale, height: bounds.height * scale)
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        touched?()
        countPencils(touches, by: 1)
        touchInput?.contacts(touches, event: event, in: self)
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        touchInput?.contacts(touches, event: event, in: self)
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        touchInput?.contacts(touches, event: event, in: self)
        countPencils(touches, by: -1)
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        touchInput?.contacts(touches, event: event, in: self)
        countPencils(touches, by: -1)
    }

    private func countPencils(_ touches: Set<UITouch>, by step: Int) {
        let changed = touches.filter { $0.type == .pencil }.count
        guard changed > 0 else { return }
        let was = pencils
        pencils = max(0, pencils + step * changed)
        if (was == 0) != (pencils == 0) { pencilDown?(pencils > 0) }
    }

    override func touchesEstimatedPropertiesUpdated(_ touches: Set<UITouch>) {
        touchInput?.estimatesUpdated(touches, in: self)
    }
}
