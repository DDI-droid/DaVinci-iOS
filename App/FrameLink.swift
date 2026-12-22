import UIKit

/// Calls back once per display update at the display's full rate, after the update's touches. While the Pencil is down it
/// asks for iPadOS 18's low-latency mode for drawing apps, whose frames follow the Pencil samples that arrive mid-update.
@MainActor
final class FrameLink: NSObject {
    private let frame: @MainActor () -> Void
    private var displayLink: CADisplayLink?
    private var updateLink: AnyObject?

    init(view: UIView, screen: UIScreen, frame: @escaping @MainActor () -> Void) {
        self.frame = frame
        super.init()
        let fastest = Float(screen.maximumFramesPerSecond)
        let rate = CAFrameRateRange(minimum: fastest, maximum: fastest, preferred: fastest)
        if #available(iOS 18, *) {
            let link = UIUpdateLink(view: view)
            link.addAction(to: .afterEventDispatch) { [weak self] _, info in
                if !info.isLowLatencyEventDispatchConfirmed { self?.frame() }
            }
            link.addAction(to: .afterLowLatencyEventDispatch) { [weak self] _, _ in self?.frame() }
            link.preferredFrameRateRange = rate
            link.requiresContinuousUpdates = true
            link.isEnabled = true
            updateLink = link
        } else {
            let link = CADisplayLink(target: self, selector: #selector(tick))
            link.preferredFrameRateRange = rate
            link.add(to: .main, forMode: .common)
            displayLink = link
        }
    }

    var lowLatency = false {
        didSet {
            guard #available(iOS 18, *), let link = updateLink as? UIUpdateLink else { return }
            link.wantsLowLatencyEventDispatch = lowLatency
            link.wantsImmediatePresentation = lowLatency
        }
    }

    func stop() {
        displayLink?.invalidate()
        displayLink = nil
        if #available(iOS 18, *) { (updateLink as? UIUpdateLink)?.isEnabled = false }
        updateLink = nil
    }

    @objc private func tick() { frame() }
}
