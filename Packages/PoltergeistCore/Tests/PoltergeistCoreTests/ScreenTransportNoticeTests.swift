import XCTest
import PoltergeistCore

final class ScreenTransportNoticeTests: XCTestCase {
    func testSavedNoticeScopesAndRelaunch() throws {
        var notice = ScreenTransportNotice()
        var screen = SavedScreen(name: "Test", host: "example.test")
        XCTAssertTrue(notice.requiresNotice(for: screen, saved: true))
        notice.acknowledge(screen, saved: true)
        screen.name = "Renamed"
        XCTAssertFalse(notice.requiresNotice(for: screen, saved: true))
        XCTAssertTrue(ScreenTransportNotice().requiresNotice(for: screen, saved: true))
        XCTAssertTrue(notice.requiresNotice(for: SavedScreen(name: "Copy", host: screen.host), saved: true))
        screen.port += 1
        XCTAssertTrue(notice.requiresNotice(for: screen, saved: true))
        notice.acknowledge(screen, saved: true)
        screen.host = "other.test"
        XCTAssertTrue(notice.requiresNotice(for: screen, saved: true))
    }

    func testNearbyCannotRememberOrReuseAcknowledgment() {
        var notice = ScreenTransportNotice()
        let screen = SavedScreen(name: "Nearby", host: "nearby.test")
        notice.acknowledge(screen, saved: false)
        XCTAssertTrue(notice.requiresNotice(for: screen, saved: true))
        notice.acknowledge(screen, saved: true)
        XCTAssertTrue(notice.requiresNotice(for: screen, saved: false))
    }
}
