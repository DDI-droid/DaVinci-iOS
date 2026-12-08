import UIKit
import XCTest

@testable import DaVinci

final class TouchTranslatorTests: XCTestCase {
    private var records: [InputRecord] = []
    private lazy var translator = TouchTranslator { [unowned self] in self.records.append($0) }
    // Contacts stand in for UITouch objects, kept alive so their identities stay distinct.
    private let contacts = [NSObject(), NSObject(), NSObject(), NSObject()]
    private var pencil: ObjectIdentifier { ObjectIdentifier(contacts[0]) }
    private var finger: ObjectIdentifier { ObjectIdentifier(contacts[1]) }
    private var otherFinger: ObjectIdentifier { ObjectIdentifier(contacts[2]) }
    private var hoverSession: ObjectIdentifier { ObjectIdentifier(contacts[3]) }

    private func sample(_ contact: ObjectIdentifier, _ type: UITouch.TouchType, _ phase: UITouch.Phase, x: CGFloat = 10, time: TimeInterval = 1) -> TouchSample {
        TouchSample(contact: contact, type: type, phase: phase, location: CGPoint(x: x, y: 20), time: time,
                    force: 1, maximumForce: 4, altitude: 0.8, azimuth: 1.2, roll: 0.3)
    }

    func testAPencilContactKeepsOneNumberAndThePredictedSampleIsMarked() {
        translator.contact(sample(pencil, .pencil, .began))
        translator.contact(sample(pencil, .pencil, .moved, x: 11))
        translator.contact(sample(pencil, .pencil, .moved, x: 12), predicted: true)
        translator.contact(sample(pencil, .pencil, .ended, x: 12))
        XCTAssertEqual(records.map { $0.phase }, [.down, .move, .move, .up])
        XCTAssertEqual(Set(records.map { $0.pointer }), [1])
        XCTAssertEqual(records.map { $0.predicted }, [false, false, true, false])
        XCTAssertTrue(records.allSatisfy { $0.source == .pencil && $0.primary })
        XCTAssertEqual(records[0].pressure, 0.25)
        XCTAssertEqual(records[0].altitude, 0.8, accuracy: 1e-6)
        XCTAssertEqual(records[0].roll, 0.3, accuracy: 1e-6)
    }

    func testNumbersAreNeverReusedAndOnlyTheFirstFingerDownIsPrimary() {
        translator.contact(sample(finger, .direct, .began))
        translator.contact(sample(otherFinger, .direct, .began))
        translator.contact(sample(finger, .direct, .ended))
        translator.contact(sample(otherFinger, .direct, .ended))
        translator.contact(sample(finger, .direct, .began))
        XCTAssertEqual(records.map { $0.pointer }, [1, 2, 1, 2, 3])
        XCTAssertEqual(records.map { $0.primary }, [true, false, true, false, true])
        XCTAssertTrue(records.allSatisfy { $0.source == .finger && $0.pressure == -1 })
    }

    func testAnEstimatedSampleSettlesOnceUIKitExpectsNothingMore() {
        var estimated = sample(pencil, .pencil, .began)
        estimated.expectingUpdates = true
        estimated.estimation = 7
        translator.contact(estimated)
        var update = estimated
        update.force = 2
        translator.settled(update)
        XCTAssertEqual(records.count, 1)
        update.expectingUpdates = false
        translator.settled(update)
        translator.settled(update)
        XCTAssertEqual(records.count, 2)
        XCTAssertTrue(records[0].estimated)
        XCTAssertEqual(records[0].estimation, 7)
        XCTAssertEqual(records[1].kind, .settle)
        XCTAssertEqual(records[1].pointer, records[0].pointer)
        XCTAssertEqual(records[1].estimation, 7)
        XCTAssertEqual(records[1].pressure, 0.5)
    }

    func testAHoverHasItsOwnNumberAndEnds() {
        let session = hoverSession
        translator.hover(HoverSample(session: session, type: .pencil, ended: false, location: .zero, time: 1))
        translator.hover(HoverSample(session: session, type: .pencil, ended: false, location: .zero, time: 2))
        translator.hover(HoverSample(session: session, type: .pencil, ended: true, location: .zero, time: 3))
        translator.hover(HoverSample(session: session, type: .indirectPointer, ended: false, location: .zero, time: 4))
        XCTAssertEqual(records.map { $0.phase }, [.hover, .hover, .hoverEnd, .hover])
        XCTAssertEqual(records.map { $0.pointer }, [1, 1, 1, 2])
        XCTAssertEqual(records.last?.source, .mouse)
    }

    func testPencilTapAndSqueezeArePositionedOnlyWhenTheIPadReportsTheHoverPosition() {
        translator.pencilTap(time: 1, at: CGPoint(x: 30, y: 40))
        translator.pencilSqueeze(.down, time: 2, at: CGPoint(x: 31, y: 41))
        translator.pencilTap(time: 3)
        XCTAssertEqual(records.map { $0.positioned }, [true, true, false])
        XCTAssertEqual(records.map { $0.x }, [30, 31, 0])
        XCTAssertEqual(records.map { $0.y }, [40, 41, 0])
    }

    func testPencilTapAndSqueezeCarryTheirPhases() {
        translator.pencilTap(time: 1)
        translator.pencilSqueeze(.down, time: 2)
        translator.pencilSqueeze(.up, time: 3)
        XCTAssertEqual(records.map { $0.kind }, [.pencilTap, .pencilSqueeze, .pencilSqueeze])
        XCTAssertEqual(records.map { $0.phase }, [.down, .down, .up])
        XCTAssertTrue(records.allSatisfy { $0.source == .pencil })
    }
}
