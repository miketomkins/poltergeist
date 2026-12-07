import XCTest
import Foundation
@testable import PoltergeistSSH

/// Runs against scripts/qa/fake_ssh.py. Skipped unless the server is up:
///   PG_FAKE_SSH_PORT       port of a normal server (user qa / password ghost)
///   PG_FAKE_SSH_LOG        its JSON-lines log
///   PG_FAKE_SSH_KEYS_PORT  optional: port of a second server started with --keys-only
final class SSHTerminalLiveTests: XCTestCase {
    private var port: Int!
    private var logPath: String!

    override func setUpWithError() throws {
        let env = ProcessInfo.processInfo.environment
        guard let portText = env["PG_FAKE_SSH_PORT"], let port = Int(portText),
              let log = env["PG_FAKE_SSH_LOG"] else {
            throw XCTSkip("fake_ssh.py not running (set PG_FAKE_SSH_PORT and PG_FAKE_SSH_LOG)")
        }
        self.port = port
        self.logPath = log
    }

    private var target: SSHTarget { SSHTarget(host: "127.0.0.1", port: port, username: "qa") }

    private func events() throws -> [[String: Any]] {
        let text = try String(contentsOfFile: logPath, encoding: .utf8)
        return text.split(separator: "\n").compactMap {
            try? JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any]
        }
    }

    private func serverKey() throws -> String {
        let listening = try events().last { $0["event"] as? String == "listening" }
        return try XCTUnwrap(listening?["host_key"] as? String)
    }

    private func open(password: String = "ghost", trusted: String?,
                      output: OutputBox = OutputBox(), closed: CloseBox = CloseBox(),
                      columns: Int = 80, rows: Int = 24, port: Int? = nil) async throws -> SSHTerminal {
        var target = self.target
        if let port { target.port = port }
        return try await SSHTerminal.open(
            target: target, password: password, trustedHostKey: trusted,
            columns: columns, rows: rows,
            onOutput: { output.append($0) },
            onClose: { closed.set($0) })
    }

    func testFirstConnectionStopsAtTheHostKeyBeforeSendingThePassword() async throws {
        let before = try events().count
        do {
            _ = try await open(trusted: nil)
            XCTFail("expected the host key to need trust")
        } catch SSHTerminalError.hostKeyNotTrusted(let presented) {
            XCTAssertEqual(presented, try serverKey())
        }
        try await Task.sleep(nanoseconds: 300_000_000)
        let auth = try events().dropFirst(before).filter { $0["event"] as? String == "auth" }
        XCTAssertTrue(auth.isEmpty, "no password may be sent before the key is trusted: \(auth)")
    }

    func testChangedKeyIsBlockedBeforeSendingThePassword() async throws {
        let other = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAINUDgvthkMaTPeBRS1+PCa//uYPK7LLEbhALGwdEpEXk"
        let before = try events().count
        do {
            _ = try await open(trusted: other)
            XCTFail("expected a changed key")
        } catch SSHTerminalError.hostKeyChanged(let presented) {
            XCTAssertEqual(presented, try serverKey())
        }
        try await Task.sleep(nanoseconds: 300_000_000)
        XCTAssertTrue(try events().dropFirst(before).filter { $0["event"] as? String == "auth" }.isEmpty)
    }

    func testWrongPasswordIsAuthenticationFailed() async throws {
        do {
            _ = try await open(password: "nope", trusted: try serverKey())
            XCTFail("expected authentication to fail")
        } catch let error as SSHTerminalError {
            XCTAssertEqual(error, .authenticationFailed)
        }
    }

    func testShellSessionEchoesResizesAndCloses() async throws {
        let output = OutputBox()
        let closed = CloseBox()
        let before = try events().count
        let terminal = try await open(trusted: try serverKey(), output: output, closed: closed,
                                      columns: 91, rows: 33)
        XCTAssertEqual(terminal.hostKey, try serverKey())
        try await output.waitFor("qa@fake ~ % ")

        terminal.send(Array("hello\r".utf8))
        try await output.waitFor("you typed: hello")

        terminal.resize(columns: 120, rows: 40)
        terminal.send([0x03])
        try await output.waitFor("^C")

        let new = try events().dropFirst(before)
        let pty = try XCTUnwrap(new.first { $0["event"] as? String == "pty" })
        XCTAssertEqual(pty["term"] as? String, "xterm-256color")
        XCTAssertEqual(pty["cols"] as? Int, 91)
        XCTAssertEqual(pty["rows"] as? Int, 33)
        let resize = try XCTUnwrap(new.first { $0["event"] as? String == "resize" })
        XCTAssertEqual(resize["cols"] as? Int, 120)
        XCTAssertEqual(resize["rows"] as? Int, 40)
        XCTAssertTrue(new.contains { $0["event"] as? String == "recv" && $0["hex"] as? String == "03" })
        XCTAssertTrue(new.contains { $0["event"] as? String == "env" && $0["name"] as? String == "LANG" })

        terminal.close()
        try await closed.waitUntilClosed()
        XCTAssertNil(closed.error)
    }

    func testShellExitEndsTheSessionCleanly() async throws {
        let output = OutputBox()
        let closed = CloseBox()
        let terminal = try await open(trusted: try serverKey(), output: output, closed: closed)
        try await output.waitFor("qa@fake ~ % ")
        terminal.send(Array("exit\r".utf8))
        try await closed.waitUntilClosed()
        XCTAssertNil(closed.error)
    }

    /// A keys-only server can't be told apart from a wrong password (see
    /// `SSHTerminalError.authenticationFailed`); the app's prompt mentions both.
    func testKeysOnlyServerIsAuthenticationFailed() async throws {
        guard let text = ProcessInfo.processInfo.environment["PG_FAKE_SSH_KEYS_PORT"],
              let keysPort = Int(text) else {
            throw XCTSkip("PG_FAKE_SSH_KEYS_PORT not set")
        }
        do {
            // Trust whatever it presents: this test is about authentication only.
            var trusted: String?
            do {
                _ = try await open(trusted: nil, port: keysPort)
            } catch SSHTerminalError.hostKeyNotTrusted(let key) {
                trusted = key
            }
            _ = try await open(trusted: trusted, port: keysPort)
            XCTFail("expected password login to be refused")
        } catch let error as SSHTerminalError {
            XCTAssertEqual(error, .authenticationFailed)
        }
    }

    func testRefusedPortIsAConnectionFailure() async throws {
        do {
            _ = try await open(trusted: nil, port: 1)
            XCTFail("expected a connection failure")
        } catch SSHTerminalError.connectionFailed(let message) {
            XCTAssertFalse(message.isEmpty)
        }
    }
}

final class OutputBox: @unchecked Sendable {
    private let lock = NSLock()
    private var bytes: [UInt8] = []

    func append(_ chunk: [UInt8]) { lock.withLock { bytes += chunk } }
    var text: String { lock.withLock { String(decoding: bytes, as: UTF8.self) } }

    func waitFor(_ needle: String, timeout: TimeInterval = 5) async throws {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if text.contains(needle) { return }
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        XCTFail("timed out waiting for \(needle.debugDescription); got \(text.debugDescription)")
    }
}

final class CloseBox: @unchecked Sendable {
    private let lock = NSLock()
    private var done = false
    private var _error: Error?

    func set(_ error: Error?) { lock.withLock { done = true; _error = error } }
    var error: Error? { lock.withLock { _error } }
    var isClosed: Bool { lock.withLock { done } }

    func waitUntilClosed(timeout: TimeInterval = 5) async throws {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if isClosed { return }
            try await Task.sleep(nanoseconds: 50_000_000)
        }
        XCTFail("session did not close")
    }
}
