import UIKit

/// One input record as the app makes it, before it crosses into C++.
struct InputRecord: Equatable {
    enum Kind { case pointer, settle, pencilTap, pencilSqueeze }
    enum Source { case finger, pencil, mouse }
    enum Phase { case down, move, up, cancel, hover, hoverEnd }

    var kind = Kind.pointer
    var source = Source.finger
    var phase = Phase.down
    var predicted = false
    var estimated = false
    var primary = false
    /// A Pencil double-tap or squeeze at the Pencil's hover position, held in x and y.
    var positioned = false
    var pointer: UInt32 = 0
    var estimation: UInt64 = 0
    var time: TimeInterval = 0
    var x: Float = 0
    var y: Float = 0
    var pressure: Float = -1
    var altitude: Float = 0
    var azimuth: Float = 0
    var roll: Float = 0
}

/// What one UIKit sample says, read while its event is delivered, so the mapping to input records needs no UITouch.
struct TouchSample {
    var contact: ObjectIdentifier
    var type: UITouch.TouchType
    var phase: UITouch.Phase
    var location: CGPoint
    var time: TimeInterval
    var force: CGFloat = 0
    var maximumForce: CGFloat = 0
    var altitude: CGFloat = 0
    var azimuth: CGFloat = 0
    var roll: CGFloat = 0
    var expectingUpdates = false
    var estimation: NSNumber?
}

/// A hover in progress, from a hover gesture recognizer.
struct HoverSample {
    var session: ObjectIdentifier
    var type: UITouch.TouchType
    var ended: Bool
    var location: CGPoint
    var time: TimeInterval
    var altitude: CGFloat = 0
    var azimuth: CGFloat = 0
    var roll: CGFloat = 0
}

/// Turns UIKit samples into the board's input records: one number per contact or hover, never reused; the first
/// contact of a source down is primary; predicted samples are marked; estimated Pencil values settle later.
final class TouchTranslator {
    /// Estimates still waiting for their final values; UIKit may never send some, so the oldest are forgotten.
    static let awaitingLimit = 256

    private let send: (InputRecord) -> Void
    private var nextPointer: UInt32 = 1
    private var contacts: [ObjectIdentifier: UInt32] = [:]
    private var hovers: [ObjectIdentifier: UInt32] = [:]
    private var primaries: [Int: UInt32] = [:]
    private var awaiting: [UInt64: UInt32] = [:]

    init(send: @escaping (InputRecord) -> Void) {
        self.send = send
    }

    func contact(_ s: TouchSample, predicted: Bool = false) {
        let pointer = contacts[s.contact] ?? begin(s)
        var record = pointerRecord(s, pointer: pointer)
        record.phase = TouchTranslator.phase(of: s.phase)
        record.predicted = predicted
        record.primary = primaries[s.type.rawValue] == pointer
        if !predicted, s.expectingUpdates, let index = s.estimation?.uint64Value {
            record.estimated = true
            record.estimation = index
            remember(estimate: index, pointer: pointer)
        }
        send(record)
        if !predicted && (s.phase == .ended || s.phase == .cancelled) { end(s, pointer: pointer) }
    }

    /// UIKit's later values for an estimated sample; the record goes out once nothing more is expected.
    func settled(_ s: TouchSample) {
        guard !s.expectingUpdates, let index = s.estimation?.uint64Value, let pointer = awaiting.removeValue(forKey: index) else { return }
        var record = pointerRecord(s, pointer: pointer)
        record.kind = .settle
        record.estimation = index
        send(record)
    }

    func hover(_ s: HoverSample) {
        let pointer = hovers[s.session] ?? newPointer()
        hovers[s.session] = s.ended ? nil : pointer
        var record = InputRecord()
        record.source = TouchTranslator.source(of: s.type)
        record.phase = s.ended ? .hoverEnd : .hover
        record.pointer = pointer
        record.time = s.time
        record.x = Float(s.location.x)
        record.y = Float(s.location.y)
        record.altitude = Float(s.altitude)
        record.azimuth = Float(s.azimuth)
        record.roll = Float(s.roll)
        send(record)
    }

    /// `location` is the Pencil's hover position, when the iPad reports one.
    func pencilTap(time: TimeInterval, at location: CGPoint? = nil) {
        send(pencilRecord(kind: .pencilTap, phase: .down, time: time, at: location))
    }

    func pencilSqueeze(_ phase: InputRecord.Phase, time: TimeInterval, at location: CGPoint? = nil) {
        send(pencilRecord(kind: .pencilSqueeze, phase: phase, time: time, at: location))
    }

    static func source(of type: UITouch.TouchType) -> InputRecord.Source {
        switch type {
        case .pencil: return .pencil
        case .indirectPointer, .indirect: return .mouse
        default: return .finger
        }
    }

    static func phase(of phase: UITouch.Phase) -> InputRecord.Phase {
        switch phase {
        case .began: return .down
        case .ended: return .up
        case .cancelled: return .cancel
        case .regionEntered, .regionMoved: return .hover
        case .regionExited: return .hoverEnd
        default: return .move
        }
    }

    private func newPointer() -> UInt32 {
        defer { nextPointer += 1 }
        return nextPointer
    }

    private func begin(_ s: TouchSample) -> UInt32 {
        let pointer = newPointer()
        contacts[s.contact] = pointer
        if primaries[s.type.rawValue] == nil { primaries[s.type.rawValue] = pointer }
        return pointer
    }

    private func end(_ s: TouchSample, pointer: UInt32) {
        contacts[s.contact] = nil
        if primaries[s.type.rawValue] == pointer { primaries[s.type.rawValue] = nil }
    }

    private func remember(estimate index: UInt64, pointer: UInt32) {
        awaiting[index] = pointer
        if awaiting.count > TouchTranslator.awaitingLimit, let oldest = awaiting.keys.min() { awaiting[oldest] = nil }
    }

    private func pointerRecord(_ s: TouchSample, pointer: UInt32) -> InputRecord {
        var record = InputRecord()
        record.source = TouchTranslator.source(of: s.type)
        record.pointer = pointer
        record.time = s.time
        record.x = Float(s.location.x)
        record.y = Float(s.location.y)
        if s.type == .pencil {
            record.pressure = s.maximumForce > 0 ? Float(s.force / s.maximumForce) : -1
            record.altitude = Float(s.altitude)
            record.azimuth = Float(s.azimuth)
            record.roll = Float(s.roll)
        }
        return record
    }

    private func pencilRecord(kind: InputRecord.Kind, phase: InputRecord.Phase, time: TimeInterval, at location: CGPoint?) -> InputRecord {
        var record = InputRecord()
        record.kind = kind
        record.source = .pencil
        record.phase = phase
        record.time = time
        if let location {
            record.positioned = true
            record.x = Float(location.x)
            record.y = Float(location.y)
        }
        return record
    }
}
