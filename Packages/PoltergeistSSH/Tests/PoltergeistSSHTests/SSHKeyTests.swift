import XCTest
import Foundation
import PoltergeistCore
@testable import PoltergeistSSH

/// Key files are generated per run with the system `ssh-keygen` (synthetic, never committed),
/// so the tests exercise exactly the format OpenSSH writes.
final class SSHKeyTests: XCTestCase {
    private var directory: URL!

    override func setUpWithError() throws {
        guard FileManager.default.isExecutableFile(atPath: "/usr/bin/ssh-keygen") else {
            throw XCTSkip("ssh-keygen not available")
        }
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("pg-sshkey-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let directory { try? FileManager.default.removeItem(at: directory) }
    }

    /// Returns (private key file text, public key line without comment).
    private func keygen(_ type: String, passphrase: String = "") throws -> (String, String) {
        let path = directory.appendingPathComponent("\(type)-\(UUID().uuidString)").path
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/ssh-keygen")
        process.arguments = ["-q", "-t", type, "-N", passphrase, "-C", "synthetic@test", "-f", path]
        try process.run()
        process.waitUntilExit()
        XCTAssertEqual(process.terminationStatus, 0)
        let privateText = try String(contentsOfFile: path, encoding: .utf8)
        let publicLine = try String(contentsOfFile: path + ".pub", encoding: .utf8)
            .split(separator: " ").prefix(2).joined(separator: " ")
        return (privateText, publicLine)
    }

    func testReadsUnencryptedEd25519File() throws {
        let (file, publicLine) = try keygen("ed25519")
        let key = try SSHPrivateKey(openSSH: file)
        XCTAssertEqual(key.publicKey, publicLine)
        XCTAssertEqual(key.rawRepresentation.count, 32)
    }

    func testReadsPassphraseProtectedFileOnlyWithTheRightPassphrase() throws {
        let (file, publicLine) = try keygen("ed25519", passphrase: "synthetic pass")
        XCTAssertEqual(try OpenSSHKeyHeader(file).isEncrypted, true)
        let info = try SSHPrivateKey.inspect(openSSH: file)
        XCTAssertEqual(info.keyType, "ssh-ed25519")
        XCTAssertTrue(info.isEncrypted)
        XCTAssertFalse(try SSHPrivateKey.inspect(openSSH: try keygen("ed25519").0).isEncrypted)
        XCTAssertEqual(try SSHPrivateKey(openSSH: file, passphrase: "synthetic pass").publicKey, publicLine)
        XCTAssertThrowsError(try SSHPrivateKey(openSSH: file)) {
            XCTAssertEqual($0 as? SSHKeyError, .passphraseRequired)
        }
        XCTAssertThrowsError(try SSHPrivateKey(openSSH: file, passphrase: "")) {
            XCTAssertEqual($0 as? SSHKeyError, .passphraseRequired)
        }
        XCTAssertThrowsError(try SSHPrivateKey(openSSH: file, passphrase: "wrong")) {
            XCTAssertEqual($0 as? SSHKeyError, .wrongPassphrase)
        }
    }

    func testOtherKeyTypesAreNamedAsUnsupported() throws {
        let (rsa, _) = try keygen("rsa")
        XCTAssertThrowsError(try SSHPrivateKey(openSSH: rsa)) {
            XCTAssertEqual($0 as? SSHKeyError, .unsupportedType("ssh-rsa"))
        }
        let (ecdsa, _) = try keygen("ecdsa", passphrase: "x")
        XCTAssertThrowsError(try SSHPrivateKey(openSSH: ecdsa, passphrase: "x")) {
            XCTAssertEqual($0 as? SSHKeyError, .unsupportedType("ecdsa-sha2-nistp256"))
        }
    }

    func testToleratesWindowsLineEndingsAndSurroundingWhitespace() throws {
        let (file, publicLine) = try keygen("ed25519")
        let crlf = "\n  " + file.replacingOccurrences(of: "\n", with: "\r\n") + "\r\n\n"
        XCTAssertEqual(try SSHPrivateKey(openSSH: crlf).publicKey, publicLine)
    }

    func testRejectsFilesThatAreNotOpenSSHKeys() throws {
        let (file, publicLine) = try keygen("ed25519")
        let lines = file.split(separator: "\n")
        let truncated = ([lines[0], lines[1]] + [lines.last!]).joined(separator: "\n")
        for text in ["", "not a key", publicLine,
                     "-----BEGIN RSA PRIVATE KEY-----\nAAAA\n-----END RSA PRIVATE KEY-----",
                     "-----BEGIN OPENSSH PRIVATE KEY-----\n!!!\n-----END OPENSSH PRIVATE KEY-----",
                     truncated] {
            XCTAssertThrowsError(try SSHPrivateKey(openSSH: text), text) {
                XCTAssertEqual($0 as? SSHKeyError, .invalidFormat)
            }
        }
    }

    func testRawRepresentationRoundTripsAndGeneratedKeysAreDistinct() throws {
        let key = SSHPrivateKey.generateEd25519()
        let restored = try SSHPrivateKey(rawEd25519: key.rawRepresentation)
        XCTAssertEqual(restored.publicKey, key.publicKey)
        XCTAssertNotEqual(SSHPrivateKey.generateEd25519().publicKey, key.publicKey)
        let parsed = try XCTUnwrap(OpenSSHPublicKey(key.publicKey))
        XCTAssertEqual(parsed.displayType, "ED25519")
        XCTAssertThrowsError(try SSHPrivateKey(rawEd25519: Data(count: 31))) {
            XCTAssertEqual($0 as? SSHKeyError, .invalidFormat)
        }
    }
}
