import UIKit

/// Calls back once per display update at the display's full rate, after the update's touches. While the Pencil is down it
/// asks for iPadOS's low-latency mode for drawing apps, whose frames follow the Pencil samples that arrive mid-update.
@MainActor
final class FrameLink {
    private let link: UIUpdateLink

    init(view: UIView, screen: UIScreen, frame: @escaping @MainActor () -> Void) {
        link = UIUpdateLink(view: view)
        link.addAction(to: .afterEventDispatch) { _, info in
            if !info.isLowLatencyEventDispatchConfirmed { frame() }
        }
        link.addAction(to: .afterLowLatencyEventDispatch) { _, _ in frame() }
        let fastest = Float(screen.maximumFramesPerSecond)
        link.preferredFrameRateRange = CAFrameRateRange(minimum: fastest, maximum: fastest, preferred: fastest)
        link.requiresContinuousUpdates = true
        link.isEnabled = true
    }

    var lowLatency = false {
        didSet {
            link.wantsLowLatencyEventDispatch = lowLatency
            link.wantsImmediatePresentation = lowLatency
        }
    }

    func stop() { link.isEnabled = false }
}
