import UIKit

/// Calls back once per display update at the display's full rate, after the update's touches; a frame longer than its update
/// leaves the next one free. While the Pencil is down it asks for iPadOS's low-latency mode for drawing apps, whose frames
/// follow the Pencil samples that arrive mid-update.
@MainActor
final class FrameLink {
    private let link: UIUpdateLink

    init(view: UIView, screen: UIScreen, frame: @escaping @MainActor () -> Void) {
        link = UIUpdateLink(view: view)
        // With no pause between frames UIKit delivers a finger's lift late, and its tap becomes a long press.
        var ranOver = false
        link.addAction(to: .afterEventDispatch) { _, info in
            guard !info.isLowLatencyEventDispatchConfirmed else { return }
            guard !ranOver else {
                ranOver = false
                return
            }
            let began = CACurrentMediaTime()
            frame()
            ranOver = CACurrentMediaTime() - began > info.completionDeadlineTime - info.modelTime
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
