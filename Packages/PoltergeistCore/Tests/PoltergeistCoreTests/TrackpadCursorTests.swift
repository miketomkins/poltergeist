import XCTest
import CoreGraphics
@testable import PoltergeistCore

final class TrackpadCursorTests: XCTestCase {
    func testStartsCentred() {
        let cursor = TrackpadCursor(bounds: CGSize(width: 1000, height: 600))
        XCTAssertEqual(cursor.position, CGPoint(x: 500, y: 300))
    }

    func testMoveAppliesDefaultSensitivity() {
        var cursor = TrackpadCursor(bounds: CGSize(width: 1000, height: 600))
        cursor.move(by: CGSize(width: 10, height: -20))
        XCTAssertEqual(cursor.position.x, 515, accuracy: 0.0001)
        XCTAssertEqual(cursor.position.y, 270, accuracy: 0.0001)
    }

    func testMoveWithCustomSensitivity() {
        var cursor = TrackpadCursor(bounds: CGSize(width: 1000, height: 600))
        cursor.move(by: CGSize(width: 10, height: 10), sensitivity: 1)
        XCTAssertEqual(cursor.position, CGPoint(x: 510, y: 310))
    }

    func testMoveIsClamped() {
        var cursor = TrackpadCursor(bounds: CGSize(width: 1000, height: 600))
        cursor.move(by: CGSize(width: 100_000, height: 100_000))
        XCTAssertLessThanOrEqual(cursor.position.x, 1000)
        XCTAssertLessThanOrEqual(cursor.position.y, 600)
        XCTAssertGreaterThanOrEqual(cursor.position.x, 999)
        XCTAssertGreaterThanOrEqual(cursor.position.y, 599)
        cursor.move(by: CGSize(width: -100_000, height: -100_000))
        XCTAssertEqual(cursor.position, .zero)
    }

    func testZeroBoundsStaysAtOrigin() {
        var cursor = TrackpadCursor(bounds: .zero)
        cursor.move(by: CGSize(width: 50, height: 50))
        XCTAssertEqual(cursor.position, .zero)
    }

    func testVelocityCurveSupportsPreciseMovesAndCapsFastSwipes() {
        func displacement(_ speed: CGFloat) -> CGFloat {
            var cursor = TrackpadCursor(bounds: CGSize(width: 1000, height: 600))
            cursor.move(byViewDelta: CGPoint(x: 8, y: 0), displayScale: 1, velocity: CGPoint(x: speed, y: 0))
            return cursor.position.x - 500
        }
        XCTAssertEqual(displacement(40), 6)
        XCTAssertEqual(displacement(100), 6)
        XCTAssertEqual(displacement(500), 12)
        XCTAssertEqual(displacement(900), 18)
        XCTAssertEqual(displacement(5000), 18)
        let samples = stride(from: CGFloat(100), through: 900, by: 10).map(displacement)
        XCTAssertEqual(samples, samples.sorted())
    }

    func testMissingOrInvalidVelocityKeepsFixedSpeed() {
        var cursor = TrackpadCursor(bounds: CGSize(width: 1000, height: 600))
        cursor.move(byViewDelta: CGPoint(x: 4, y: -6), displayScale: 0.5)
        XCTAssertEqual(cursor.position, CGPoint(x: 512, y: 282))
        cursor.move(byViewDelta: CGPoint(x: -4, y: 6), displayScale: 0.5,
                    velocity: CGPoint(x: CGFloat.nan, y: 20))
        XCTAssertEqual(cursor.position, CGPoint(x: 500, y: 300))
    }

    func testDiagonalSpeedUsesBothAxesAndZoomChangesOnlyPixelDistance() {
        var cursor = TrackpadCursor(bounds: CGSize(width: 1000, height: 600))
        let velocity = CGPoint(x: -300, y: 400) // 500 pt/s, 1.5× gain
        let delta = CGPoint(x: -6, y: 8)
        cursor.move(byViewDelta: delta, displayScale: 0.5, velocity: velocity)
        XCTAssertEqual(cursor.position, CGPoint(x: 482, y: 324))
        cursor.move(byViewDelta: delta, displayScale: 2, velocity: velocity)
        XCTAssertEqual(cursor.position, CGPoint(x: 477.5, y: 330))
    }

    func testSteadySwipeDistanceIsIndependentOfSamplingFrequency() {
        func swipe(at hz: Int) -> CGPoint {
            var cursor = TrackpadCursor(bounds: CGSize(width: 7680, height: 2160))
            let velocity = CGPoint(x: 600, y: -120)
            let delta = CGPoint(x: velocity.x / CGFloat(hz), y: velocity.y / CGFloat(hz))
            for _ in 0..<hz {
                cursor.move(byViewDelta: delta, displayScale: 0.5, velocity: velocity)
            }
            return cursor.position
        }
        let baseline = swipe(at: 60)
        XCTAssertGreaterThan(baseline.x, 3840)
        XCTAssertLessThan(baseline.y, 1080)
        for hz in [30, 90, 120] {
            let result = swipe(at: hz)
            XCTAssertEqual(result.x, baseline.x, accuracy: 0.000001)
            XCTAssertEqual(result.y, baseline.y, accuracy: 0.000001)
        }
    }

    func testAcceleratedSwipeClampsAndInvalidGeometryDoesNotMoveCursor() {
        var cursor = TrackpadCursor(bounds: CGSize(width: 100, height: 60))
        let velocity = CGPoint(x: 1200, y: -1200)
        let delta = CGPoint(x: 10, y: -10)
        for scale: CGFloat in [0, -1, .nan, .infinity] {
            cursor.move(byViewDelta: delta, displayScale: scale, velocity: velocity)
        }
        cursor.move(byViewDelta: CGPoint(x: CGFloat.nan, y: 0), displayScale: 1, velocity: velocity)
        XCTAssertEqual(cursor.position, CGPoint(x: 50, y: 30))
        cursor.move(byViewDelta: delta, displayScale: 0.25, velocity: velocity)
        XCTAssertEqual(cursor.position, CGPoint(x: 99, y: 0))
    }
}
