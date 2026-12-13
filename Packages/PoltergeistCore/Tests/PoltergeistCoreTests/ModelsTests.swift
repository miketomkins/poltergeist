import XCTest
@testable import PoltergeistCore

final class ModelsTests: XCTestCase {
    func testLegacyExceptionIsScopedToOneDestination() throws {
        var screen = SavedScreen(name: "Test", host: "example.test", clipboardSync: true)
        XCTAssertFalse(screen.allowsUnauthenticated)
        screen.allowsUnauthenticated = true
        XCTAssertFalse(screen.redirectsClipboard)
        let encoded = try JSONEncoder().encode(screen)
        var saved = try JSONDecoder().decode(SavedScreen.self, from: encoded)
        XCTAssertTrue(saved.allowsUnauthenticated)
        saved.setHost("other.test")
        XCTAssertFalse(saved.allowsUnauthenticated)
        var legacy = try XCTUnwrap(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        legacy.removeValue(forKey: "allowsUnauthenticated")
        let migrated = try JSONDecoder().decode(SavedScreen.self, from: JSONSerialization.data(withJSONObject: legacy))
        XCTAssertFalse(migrated.allowsUnauthenticated)
    }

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

    func testKnownAddressesRoundTrip() throws {
        let screen = SavedScreen(name: "Mac", host: "mac.example", knownAddresses: ["100.71.4.12", "fd7a::1"])
        let data = try JSONEncoder().encode(screen)
        let decoded = try JSONDecoder().decode(SavedScreen.self, from: data)
        XCTAssertEqual(decoded.knownAddresses, ["100.71.4.12", "fd7a::1"])
        XCTAssertEqual(SavedScreen(name: "New", host: "h").knownAddresses, [])
    }

    func testLibraryWithoutKnownAddressesStillDecodes() throws {
        // A 0.6 library entry: no knownAddresses key.
        let json = """
        {"id":"\(UUID().uuidString)","name":"Old","host":"old.local","port":5900,"os":"mac",
         "username":"","controlMode":"touch","observeOnly":false,"sortIndex":0,"connectionCount":3}
        """
        let decoded = try JSONDecoder().decode(SavedScreen.self, from: Data(json.utf8))
        XCTAssertEqual(decoded.knownAddresses, [])
        XCTAssertEqual(decoded.connectionCount, 3)
    }

    func testClipboardSyncDefaultsOff() {
        let screen = SavedScreen(name: "New", host: "h")
        XCTAssertFalse(screen.clipboardSync)
        XCTAssertFalse(screen.redirectsClipboard)
    }

    func testLibraryWithoutClipboardSyncDecodesAsOff() throws {
        // A 0.7 library entry: no clipboardSync key. Existing screens must not start syncing.
        let json = """
        {"id":"\(UUID().uuidString)","name":"Old","host":"old.local","port":5900,"os":"mac",
         "username":"","controlMode":"touch","observeOnly":false,"sortIndex":0,"connectionCount":3,
         "knownAddresses":["10.0.0.2"]}
        """
        let decoded = try JSONDecoder().decode(SavedScreen.self, from: Data(json.utf8))
        XCTAssertFalse(decoded.clipboardSync)
        XCTAssertEqual(decoded.knownAddresses, ["10.0.0.2"])
        XCTAssertEqual(decoded.connectionCount, 3)
    }

    func testClipboardSyncRoundTrip() throws {
        let screen = SavedScreen(name: "Mac", host: "mac.example", clipboardSync: true)
        let data = try JSONEncoder().encode(screen)
        let decoded = try JSONDecoder().decode(SavedScreen.self, from: data)
        XCTAssertTrue(decoded.clipboardSync)
        XCTAssertEqual(decoded, screen)
    }

    func testClipboardRedirectionNeedsSyncAndControl() {
        XCTAssertTrue(SavedScreen(name: "A", host: "h", clipboardSync: true).redirectsClipboard)
        XCTAssertFalse(SavedScreen(name: "B", host: "h", observeOnly: true, clipboardSync: true).redirectsClipboard)
        XCTAssertFalse(SavedScreen(name: "C", host: "h", observeOnly: false, clipboardSync: false).redirectsClipboard)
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
