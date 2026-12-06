import Foundation
import Network
import XCTest
@testable import PoltergeistCore

final class ConnectionFailureTests: XCTestCase {
    private struct Wrapper: Error {}

    func testClassifiesNetworkPosixCodes() {
        XCTAssertEqual(ConnectionFailureKind.classify([NWError.posix(.ECONNREFUSED)]), .refused)
        XCTAssertEqual(ConnectionFailureKind.classify([NWError.posix(.ETIMEDOUT)]), .timedOut)
        XCTAssertEqual(ConnectionFailureKind.classify([NWError.posix(.EHOSTUNREACH)]), .unreachable)
        XCTAssertEqual(ConnectionFailureKind.classify([NWError.posix(.ENETUNREACH)]), .unreachable)
        XCTAssertEqual(ConnectionFailureKind.classify([NWError.posix(.ECONNRESET)]), .closedByRemote)
    }

    func testClassifiesDNSFailure() {
        XCTAssertEqual(ConnectionFailureKind.classify([NWError.dns(-65554)]), .hostNotFound)
    }

    func testClassifiesPOSIXAndNSErrorForms() {
        XCTAssertEqual(ConnectionFailureKind.classify([POSIXError(.ECONNREFUSED)]), .refused)
        let ns = NSError(domain: NSPOSIXErrorDomain, code: Int(POSIXErrorCode.ETIMEDOUT.rawValue))
        XCTAssertEqual(ConnectionFailureKind.classify([ns]), .timedOut)
    }

    func testSkipsUnrecognisedWrappersInTheChain() {
        XCTAssertEqual(ConnectionFailureKind.classify([Wrapper(), NWError.posix(.ECONNREFUSED)]), .refused)
        XCTAssertEqual(ConnectionFailureKind.classify([Wrapper()]), .other)
        XCTAssertEqual(ConnectionFailureKind.classify([]), .other)
    }

    func testClassifiedMessagesAreOneSentenceWithoutRawCodes() {
        let kinds: [ConnectionFailureKind] = [.refused, .timedOut, .unreachable, .hostNotFound, .closedByRemote]
        for kind in kinds {
            for wasConnected in [false, true] {
                let text = ConnectionFailureMessage.text(
                    for: kind, host: "studio.local", port: 5901, wasConnected: wasConnected,
                    detail: "The operation couldn’t be completed. (Network.NWError error 61 - Connection refused)")
                XCTAssertFalse(text.contains("NWError"), "\(kind) \(wasConnected): \(text)")
                XCTAssertFalse(text.contains("error 61"), "\(kind) \(wasConnected): \(text)")
                XCTAssertFalse(text.contains("The Connection"), "\(kind) \(wasConnected): \(text)")
            }
        }
    }

    func testRefusedNamesThePort() {
        let text = ConnectionFailureMessage.text(for: .refused, host: "127.0.0.1", port: 5999,
                                                 wasConnected: false, detail: "")
        XCTAssertTrue(text.contains("port 5999"))
    }

    func testHostAppearsWhereItHelps() {
        for kind in [ConnectionFailureKind.timedOut, .unreachable, .hostNotFound] {
            XCTAssertTrue(ConnectionFailureMessage.text(for: kind, host: "studio.local", port: 5900,
                                                        wasConnected: false, detail: "").contains("studio.local"))
        }
    }

    func testUnclassifiedKeepsDetail() {
        XCTAssertEqual(ConnectionFailureMessage.text(for: .other, host: "mac", port: 5900,
                                                     wasConnected: false, detail: "Protocol error."),
                       "Couldn’t connect to mac. Protocol error.")
        XCTAssertEqual(ConnectionFailureMessage.text(for: .other, host: "mac", port: 5900,
                                                     wasConnected: false, detail: ""),
                       "Couldn’t connect to mac.")
    }
}
