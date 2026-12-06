import XCTest
@testable import PoltergeistCore

final class AddressTrustTests: XCTestCase {
    func testFirstUseSendsWithoutAsking() {
        XCTAssertEqual(AddressTrust.decision(known: [], resolved: ["100.71.4.12"]), .sendSavedPassword)
        XCTAssertEqual(AddressTrust.decision(known: [], resolved: nil), .sendSavedPassword)
    }

    func testUnchangedAddressSendsWithoutAsking() {
        XCTAssertEqual(AddressTrust.decision(known: ["100.71.4.12"], resolved: ["100.71.4.12"]),
                       .sendSavedPassword)
    }

    func testPartialOverlapCountsAsUnchanged() {
        let known = ["192.168.1.20", "fe80::1c2b:3aff:fe11:2233%en0"]
        let resolved = ["192.168.1.20", "fd7a:115c:a1e0::1"]
        XCTAssertEqual(AddressTrust.decision(known: known, resolved: resolved), .sendSavedPassword)
    }

    func testChangedAddressAsksWithPreviousAndCurrent() {
        let decision = AddressTrust.decision(known: ["100.71.4.12"], resolved: ["100.71.9.30"])
        XCTAssertEqual(decision, .ask(previous: ["100.71.4.12"], current: ["100.71.9.30"]))
    }

    func testResolutionFailureAsks() {
        XCTAssertEqual(AddressTrust.decision(known: ["100.71.4.12"], resolved: nil),
                       .ask(previous: ["100.71.4.12"], current: nil))
        XCTAssertEqual(AddressTrust.decision(known: ["100.71.4.12"], resolved: []),
                       .ask(previous: ["100.71.4.12"], current: nil))
    }

    func testComparisonIgnoresCaseAndWhitespace() {
        XCTAssertEqual(AddressTrust.decision(known: ["FD7A:115C:A1E0::1"], resolved: [" fd7a:115c:a1e0::1 "]),
                       .sendSavedPassword)
    }

    func testNormalizedDeduplicatesKeepsOrderAndCaps() {
        let input = ["10.0.0.1", "10.0.0.1", "FE80::1%EN0", "", "  "] + (2...20).map { "10.0.0.\($0)" }
        let output = AddressTrust.normalized(input)
        XCTAssertEqual(output.first, "10.0.0.1")
        XCTAssertEqual(output[1], "fe80::1%en0")
        XCTAssertEqual(output.count, AddressTrust.maximumStoredAddresses)
        XCTAssertEqual(Set(output).count, output.count)
    }

    func testDescribeAddresses() {
        XCTAssertEqual(AddressTrust.describe(["100.71.4.12"]), "100.71.4.12")
        XCTAssertEqual(AddressTrust.describe(["10.0.0.1", "fd00::1"]), "10.0.0.1 and fd00::1")
        XCTAssertEqual(AddressTrust.describe(["10.0.0.1", "10.0.0.2", "10.0.0.3"]), "10.0.0.1 and 2 more")
        XCTAssertEqual(AddressTrust.describe(nil), nil)
        XCTAssertEqual(AddressTrust.describe([]), nil)
    }

    func testChangeMessage() {
        XCTAssertEqual(
            AddressTrust.changeMessage(screenName: "Studio iMac", previous: ["100.71.4.12"], current: ["100.71.9.30"]),
            "Studio iMac was at 100.71.4.12 and is now at 100.71.9.30. Only send the saved password if you trust this Mac."
        )
        XCTAssertEqual(
            AddressTrust.changeMessage(screenName: "Studio iMac", previous: ["100.71.4.12"], current: nil),
            "Studio iMac was at 100.71.4.12, and its current address couldn't be checked. Only send the saved password if you trust this Mac."
        )
    }

    func testSystemResolverReturnsNumericLiteral() async {
        let resolved = await SystemHostResolver().resolve(host: "127.0.0.1", port: 5900, timeout: 3)
        XCTAssertEqual(resolved, ["127.0.0.1"])
    }

    func testSystemResolverEmptyHostIsNil() async {
        let resolved = await SystemHostResolver().resolve(host: "  ", port: 5900, timeout: 3)
        XCTAssertNil(resolved)
    }
}
