import XCTest
@testable import PoltergeistCore

final class WheelScrollTests: XCTestCase {
    typealias Steps = WheelScroll.Steps

    /// Record only actual wheel output, preserving the callback order and signs.
    private func record(_ samples: [CGPoint], velocity: CGPoint, hz: Int = 60) -> [Steps] {
        var wheel = WheelScroll()
        wheel.begin()
        var events = samples.map { wheel.move(by: $0) }
        wheel.end(velocity: velocity)
        for _ in 0..<hz {
            events.append(wheel.advance(by: 1 / Double(hz)))
        }
        XCTAssertFalse(wheel.isCoasting)
        return events.filter { !$0.isEmpty }
    }

    func testSlowTravelAccumulatesFractionalPointsWithoutCoasting() {
        let samples = Array(repeating: CGPoint(x: 0, y: -0.5), count: 95)
        XCTAssertEqual(record(samples, velocity: CGPoint(x: 0, y: -60)), [Steps(dy: -1), Steps(dy: -1)])
        XCTAssertTrue(record([CGPoint(x: 1, y: 15)], velocity: CGPoint(x: 0, y: 1500)).isEmpty)
    }

    func testFastFlickHasSameBoundedWheelSequenceAtMultipleRefreshRates() {
        for hz in [30, 60, 120] {
            let events = record([CGPoint(x: 0, y: 32), CGPoint(x: 0, y: 48)],
                                velocity: CGPoint(x: 0, y: 9000), hz: hz)
            XCTAssertEqual(events.reduce(0) { $0 + $1.dy }, 2 + 3 + 4)
            XCTAssertTrue(events.allSatisfy { $0.dx == 0 && $0.dy > 0 })
            if hz >= 60 {
                XCTAssertEqual(events, [Steps(dy: 2), Steps(dy: 3)] + Array(repeating: Steps(dy: 1), count: 4))
            }
        }
    }

    func testDiagonalPreservesSignsAndIndependentAxes() {
        let events = record([CGPoint(x: 8, y: -16), CGPoint(x: 8, y: -4), CGPoint(x: 32, y: -12)],
                            velocity: CGPoint(x: 600, y: -600))
        XCTAssertEqual(events, [Steps(dy: -1), Steps(dx: 1), Steps(dx: 2, dy: -1), Steps(dx: 1, dy: -1)])
    }

    func testReverseClearsOldRemainderAndRejectsStaleReleaseVelocity() {
        let samples = [CGPoint(x: 31, y: 0), CGPoint(x: -1, y: 0), CGPoint(x: -15, y: 0)]
        XCTAssertEqual(record(samples, velocity: CGPoint(x: 1200, y: 0)), [Steps(dx: 1), Steps(dx: -1)])
        XCTAssertEqual(record(Array(samples.prefix(2)), velocity: CGPoint(x: -1400, y: 0)), [Steps(dx: 1)])
    }

    func testNewTouchCancelsMomentumAndStartsWithNoRemainder() {
        var wheel = WheelScroll()
        wheel.begin()
        _ = wheel.move(by: CGPoint(x: 0, y: 31))
        wheel.end(velocity: CGPoint(x: 0, y: 2500))
        XCTAssertTrue(wheel.isCoasting)
        wheel.begin()
        XCTAssertTrue(wheel.advance(by: 1.0 / 60).isEmpty)
        XCTAssertTrue(wheel.move(by: CGPoint(x: 0, y: 1)).isEmpty)
        XCTAssertEqual(wheel.move(by: CGPoint(x: 0, y: -16)), Steps(dy: -1))
    }

    func testPinchOrViewportSuppressionDiscardsTrailingPanAndRelease() {
        var wheel = WheelScroll()
        wheel.begin()
        XCTAssertTrue(wheel.move(by: CGPoint(x: 5, y: 2)).isEmpty)
        wheel.cancel()
        XCTAssertTrue(wheel.move(by: CGPoint(x: 200, y: -180)).isEmpty)
        wheel.end(velocity: CGPoint(x: 2900, y: -2000))
        XCTAssertFalse(wheel.isCoasting)
        XCTAssertTrue(wheel.advance(by: 1.0 / 60).isEmpty)
    }

    func testModeChangeDisconnectOrStallDropsAllRemainingSteps() {
        var wheel = WheelScroll()
        wheel.begin()
        _ = wheel.move(by: CGPoint(x: 32, y: 32))
        wheel.end(velocity: CGPoint(x: 2300, y: 2300))
        XCTAssertTrue(wheel.isCoasting)
        var stalled = wheel
        wheel.cancel()
        XCTAssertTrue(wheel.advance(by: 1.0 / 60).isEmpty)
        XCTAssertFalse(wheel.isCoasting)
        XCTAssertTrue(stalled.advance(by: 0.5).isEmpty)
        XCTAssertFalse(stalled.isCoasting)
    }

    func testHardwareWheelCanRetainTwelvePointStepsWithoutAddedInertia() {
        var wheel = WheelScroll(pointsPerStep: 12)
        wheel.begin()
        XCTAssertEqual(wheel.move(by: CGPoint(x: 12, y: -24)), Steps(dx: 1, dy: -2))
        for _ in 0..<11 { XCTAssertTrue(wheel.move(by: CGPoint(x: 1, y: 0)).isEmpty) }
        XCTAssertEqual(wheel.move(by: CGPoint(x: 1, y: 0)), Steps(dx: 1))
        wheel.end(velocity: .zero)
        XCTAssertFalse(wheel.isCoasting)
    }

    func testInvalidInputDoesNotGenerateUnboundedWheelTraffic() {
        var wheel = WheelScroll()
        wheel.begin()
        XCTAssertEqual(wheel.move(by: CGPoint(x: CGFloat.greatestFiniteMagnitude, y: 0)), Steps(dx: 16))
        XCTAssertTrue(wheel.move(by: CGPoint(x: CGFloat.nan, y: 16)).isEmpty)
        wheel.end(velocity: CGPoint(x: 2000, y: 0))
        XCTAssertFalse(wheel.isCoasting)
    }
}
