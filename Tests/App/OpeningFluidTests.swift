import XCTest
import simd

@testable import DaVinci

final class OpeningFluidTests: XCTestCase {
    @MainActor
    func testRasterSamplesEveryLetter() {
        let letters = OpeningRaster.goals()
        XCTAssertEqual(letters.count, 13)
        XCTAssertTrue(letters.allSatisfy { !$0.isEmpty })
    }

    func testTheSameLetterPointsGiveTheSameFallingAndSettledCloud() {
        let goals: [[SIMD2<Float>]] = [[[-10, 0], [-8, 0], [-10, 2], [-8, 2]], [[8, 0], [10, 0], [8, 2], [10, 2]]]
        let first = OpeningFluid(goals: goals)
        let second = OpeningFluid(goals: goals)
        XCTAssertEqual(first.points(at: 0), second.points(at: 0))
        XCTAssertEqual(first.points(at: 3), second.points(at: 3))
        XCTAssertEqual(first.points(at: 3).count, 8)
        XCTAssertTrue(first.points(at: 3).allSatisfy { $0.x.isFinite && $0.y.isFinite && $0.z.isFinite })
        XCTAssertNotEqual(first.points(at: 0), first.points(at: 3))
    }
}
