import DaVinciBridge
import MetalKit
import UIKit

/// The board's Metal view, which also takes the board's touches.
final class BoardView: MTKView {
    var touchInput: TouchInput?

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        touchInput?.contacts(touches, event: event, in: self)
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        touchInput?.contacts(touches, event: event, in: self)
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        touchInput?.contacts(touches, event: event, in: self)
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        touchInput?.contacts(touches, event: event, in: self)
    }

    override func touchesEstimatedPropertiesUpdated(_ touches: Set<UITouch>) {
        touchInput?.estimatesUpdated(touches, in: self)
    }
}

/// UIKit's touches, hover and Pencil gestures on the board view, read into samples for the board: every coalesced
/// sample, predicted ones marked, and estimated Pencil values settled when UIKit sends their final values.
@MainActor
final class TouchInput: NSObject, UIPencilInteractionDelegate {
    private let translator: TouchTranslator

    init(board: dvb.Board, view: BoardView) {
        translator = TouchTranslator { record in board.feed(TouchInput.sample(of: record)) }
        super.init()
        view.isMultipleTouchEnabled = true
        view.touchInput = self
        for type in [UITouch.TouchType.pencil, .indirectPointer] {
            let hover = UIHoverGestureRecognizer(target: self, action: #selector(hovered(_:)))
            hover.allowedTouchTypes = [NSNumber(value: type.rawValue)]
            view.addGestureRecognizer(hover)
        }
        let pencil = UIPencilInteraction()
        pencil.delegate = self
        view.addInteraction(pencil)
    }

    func contacts(_ touches: Set<UITouch>, event: UIEvent?, in view: UIView) {
        for touch in touches {
            for sample in event?.coalescedTouches(for: touch) ?? [touch] {
                translator.contact(TouchInput.sample(sample, of: touch, in: view))
            }
            for sample in event?.predictedTouches(for: touch) ?? [] {
                translator.contact(TouchInput.sample(sample, of: touch, in: view), predicted: true)
            }
        }
    }

    func estimatesUpdated(_ touches: Set<UITouch>, in view: UIView) {
        for touch in touches {
            translator.settled(TouchInput.sample(touch, of: touch, in: view))
        }
    }

    @objc private func hovered(_ recognizer: UIHoverGestureRecognizer) {
        guard let view = recognizer.view, recognizer.state != .possible, recognizer.state != .failed,
              let rawType = recognizer.allowedTouchTypes.first?.intValue, let type = UITouch.TouchType(rawValue: rawType)
        else { return }
        var sample = HoverSample(session: ObjectIdentifier(recognizer), type: type,
                                 ended: recognizer.state == .ended || recognizer.state == .cancelled,
                                 location: recognizer.location(in: view), time: CACurrentMediaTime())
        if type == .pencil {
            sample.altitude = recognizer.altitudeAngle
            sample.azimuth = recognizer.azimuthAngle(in: view)
            if #available(iOS 17.5, *) { sample.roll = recognizer.rollAngle }
        }
        translator.hover(sample)
    }

    /// The hover pose's location is in the interaction's view, the board view, as touches are.
    @available(iOS 17.5, *)
    func pencilInteraction(_ interaction: UIPencilInteraction, didReceiveTap tap: UIPencilInteraction.Tap) {
        translator.pencilTap(time: tap.timestamp, at: tap.hoverPose?.location)
    }

    @available(iOS 17.5, *)
    func pencilInteraction(_ interaction: UIPencilInteraction, didReceiveSqueeze squeeze: UIPencilInteraction.Squeeze) {
        translator.pencilSqueeze(TouchInput.phase(of: squeeze.phase), time: squeeze.timestamp, at: squeeze.hoverPose?.location)
    }

    /// Before iPadOS 17.5 a double-tap arrives here, without a time of its own.
    func pencilInteractionDidTap(_ interaction: UIPencilInteraction) {
        translator.pencilTap(time: CACurrentMediaTime())
    }

    @available(iOS 17.5, *)
    private static func phase(of phase: UIPencilInteraction.Phase) -> InputRecord.Phase {
        switch phase {
        case .began: return .down
        case .changed: return .move
        case .ended: return .up
        default: return .cancel
        }
    }

    private static func sample(of r: InputRecord) -> dvb.InputSample {
        var s = dvb.InputSample()
        switch r.kind {
        case .pointer: s.kind = .pointer
        case .settle: s.kind = .settle
        case .pencilTap: s.kind = .pencilTap
        case .pencilSqueeze: s.kind = .pencilSqueeze
        }
        switch r.source {
        case .finger: s.source = .finger
        case .pencil: s.source = .pencil
        case .mouse: s.source = .mouse
        }
        switch r.phase {
        case .down: s.phase = .down
        case .move: s.phase = .move
        case .up: s.phase = .up
        case .cancel: s.phase = .cancel
        case .hover: s.phase = .hover
        case .hoverEnd: s.phase = .hoverEnd
        }
        s.predicted = r.predicted
        s.estimated = r.estimated
        s.primary = r.primary
        s.positioned = r.positioned
        s.pointer = r.pointer
        s.estimation = r.estimation
        s.time = r.time
        s.x = r.x
        s.y = r.y
        s.pressure = r.pressure
        s.altitude = r.altitude
        s.azimuth = r.azimuth
        s.roll = r.roll
        return s
    }

    private static func sample(_ touch: UITouch, of contact: UITouch, in view: UIView) -> TouchSample {
        var sample = TouchSample(contact: ObjectIdentifier(contact), type: touch.type, phase: touch.phase,
                                 location: touch.preciseLocation(in: view), time: touch.timestamp)
        guard touch.type == .pencil else { return sample }
        sample.force = touch.force
        sample.maximumForce = touch.maximumPossibleForce
        sample.altitude = touch.altitudeAngle
        sample.azimuth = touch.azimuthAngle(in: view)
        if #available(iOS 17.5, *) { sample.roll = touch.rollAngle }
        sample.expectingUpdates = !touch.estimatedPropertiesExpectingUpdates.isEmpty
        sample.estimation = touch.estimationUpdateIndex
        return sample
    }
}
