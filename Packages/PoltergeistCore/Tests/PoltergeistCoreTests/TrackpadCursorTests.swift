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
}
