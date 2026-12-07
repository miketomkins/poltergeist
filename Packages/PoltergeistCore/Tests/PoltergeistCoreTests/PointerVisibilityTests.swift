import XCTest
@testable import PoltergeistCore

final class PointerVisibilityTests: XCTestCase {
    func testHidesSystemPointerWhileRemoteCursorIsDrawn() {
        XCTAssertTrue(PointerVisibility.hidesSystemPointer(
            observeOnly: false, hasViewport: true, hasRemoteCursorImage: true))
    }

    /// Issue #45: with no remote cursor image nothing else marks the pointer, so the
    /// iPadOS pointer must stay visible.
    func testKeepsSystemPointerWithoutRemoteCursorImage() {
        XCTAssertFalse(PointerVisibility.hidesSystemPointer(
            observeOnly: false, hasViewport: true, hasRemoteCursorImage: false))
    }

    func testKeepsSystemPointerInObserveOnly() {
        XCTAssertFalse(PointerVisibility.hidesSystemPointer(
            observeOnly: true, hasViewport: true, hasRemoteCursorImage: true))
    }

    func testKeepsSystemPointerBeforeTheFirstFrame() {
        XCTAssertFalse(PointerVisibility.hidesSystemPointer(
            observeOnly: false, hasViewport: false, hasRemoteCursorImage: true))
    }
}
