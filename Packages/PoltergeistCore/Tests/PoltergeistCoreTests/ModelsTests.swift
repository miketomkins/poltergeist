import XCTest
@testable import PoltergeistCore

final class ModelsTests: XCTestCase {
    func testSavedScreenDefaults() {
        let screen = SavedScreen(name: "Mac mini", host: "mini.local")
        XCTAssertEqual(screen.port, 5900)
        XCTAssertEqual(screen.os, .mac)
        XCTAssertEqual(screen.username, "")
        XCTAssertNil(screen.groupID)
        XCTAssertEqual(screen.controlMode, .touch)
        XCTAssertFalse(screen.observeOnly)
        XCTAssertNil(screen.lastConnectedAt)
        XCTAssertEqual(screen.sortIndex, 0)
    }

    func testSavedScreenCodableRoundTrip() throws {
        let screen = SavedScreen(name: "Pi", host: "10.0.0.5", port: 5901, os: .raspberryPi,
                                 username: "pi", groupID: UUID(), controlMode: .trackpad,
                                 observeOnly: true,
                                 lastConnectedAt: Date(timeIntervalSince1970: 1_700_000_000),
                                 sortIndex: 4)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(screen)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let decoded = try decoder.decode(SavedScreen.self, from: data)
        XCTAssertEqual(decoded, screen)
    }

    func testScreenGroupCodableRoundTrip() throws {
        let group = ScreenGroup(name: "Office", sortIndex: 2)
        let data = try JSONEncoder().encode(group)
        let decoded = try JSONDecoder().decode(ScreenGroup.self, from: data)
        XCTAssertEqual(decoded, group)
    }

    func testRemoteOSDisplayNames() {
        XCTAssertEqual(RemoteOS.mac.displayName, "Mac")
        XCTAssertEqual(RemoteOS.windows.displayName, "Windows")
        XCTAssertEqual(RemoteOS.linux.displayName, "Linux")
        XCTAssertEqual(RemoteOS.raspberryPi.displayName, "Raspberry Pi")
        XCTAssertEqual(RemoteOS.allCases.count, 4)
    }

    func testControlModeRawValues() {
        XCTAssertEqual(ControlMode.touch.rawValue, "touch")
        XCTAssertEqual(ControlMode.trackpad.rawValue, "trackpad")
    }
}
