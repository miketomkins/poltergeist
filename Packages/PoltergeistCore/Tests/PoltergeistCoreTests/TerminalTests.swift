import XCTest
@testable import PoltergeistCore

final class HostKeyTrustTests: XCTestCase {
    // Throwaway keys generated with ssh-keygen; fingerprints from `ssh-keygen -lf`.
    let ed25519 = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAINUDgvthkMaTPeBRS1+PCa//uYPK7LLEbhALGwdEpEXk test"
    let ecdsa = "ecdsa-sha2-nistp256 AAAAE2VjZHNhLXNoYTItbmlzdHAyNTYAAAAIbmlzdHAyNTYAAABBBAKdlpB8aNHj9F4seZjBcuDBbEN2GB3aTZ0w9hWMJb25lZyXBX5T42fQ31BPG2vI7klFDujE9CjiOf1qkm1Hirk= test"

    func testFingerprintsMatchSSHKeygen() throws {
        XCTAssertEqual(try XCTUnwrap(OpenSSHPublicKey(ed25519)).sha256Fingerprint,
                       "SHA256:2o4z0tPXt7S/WVAM9a5cVyA9xI2BqLx0c+HYLMSY9uA")
        XCTAssertEqual(try XCTUnwrap(OpenSSHPublicKey(ecdsa)).sha256Fingerprint,
                       "SHA256:1N30G5JDboX0siwUgwGKU7VJ+BmYYKMoDBl/DYaEIyA")
    }

    func testDisplayType() throws {
        XCTAssertEqual(try XCTUnwrap(OpenSSHPublicKey(ed25519)).displayType, "ED25519")
        XCTAssertEqual(try XCTUnwrap(OpenSSHPublicKey(ecdsa)).displayType, "ECDSA P-256")
    }

    func testRejectsMalformedKeys() {
        XCTAssertNil(OpenSSHPublicKey(""))
        XCTAssertNil(OpenSSHPublicKey("ssh-ed25519"))
        XCTAssertNil(OpenSSHPublicKey("ssh-ed25519 !!!notbase64"))
        // Prefix disagrees with the algorithm inside the blob.
        XCTAssertNil(OpenSSHPublicKey("ssh-rsa AAAAC3NzaC1lZDI1NTE5AAAAINUDgvthkMaTPeBRS1+PCa//uYPK7LLEbhALGwdEpEXk"))
    }

    func testFirstUseAsks() {
        XCTAssertEqual(HostKeyTrust.decision(presented: ed25519, trusted: nil), .askToTrust)
    }

    func testSameKeyIsTrustedIgnoringComment() {
        let noComment = String(ed25519.dropLast(" test".count))
        XCTAssertEqual(HostKeyTrust.decision(presented: noComment, trusted: ed25519), .trusted)
    }

    func testDifferentKeyIsChanged() {
        XCTAssertEqual(HostKeyTrust.decision(presented: ecdsa, trusted: ed25519), .changed)
        XCTAssertEqual(HostKeyTrust.decision(presented: "garbage", trusted: ed25519), .changed)
    }

    func testUnreadableTrustedKeyAsksAgain() {
        XCTAssertEqual(HostKeyTrust.decision(presented: ed25519, trusted: "garbage"), .askToTrust)
    }
}

final class TerminalKeyTests: XCTestCase {
    func testControlBytes() {
        XCTAssertEqual(TerminalKey.escape.bytes(), [0x1b])
        XCTAssertEqual(TerminalKey.tab.bytes(), [0x09])
    }

    func testArrowsInNormalCursorMode() {
        XCTAssertEqual(TerminalKey.up.bytes(), [0x1b, 0x5b, 0x41])     // ESC [ A
        XCTAssertEqual(TerminalKey.down.bytes(), [0x1b, 0x5b, 0x42])   // ESC [ B
        XCTAssertEqual(TerminalKey.right.bytes(), [0x1b, 0x5b, 0x43])  // ESC [ C
        XCTAssertEqual(TerminalKey.left.bytes(), [0x1b, 0x5b, 0x44])   // ESC [ D
    }

    func testArrowsInApplicationCursorMode() {
        XCTAssertEqual(TerminalKey.up.bytes(applicationCursor: true), [0x1b, 0x4f, 0x41])  // ESC O A
        XCTAssertEqual(TerminalKey.left.bytes(applicationCursor: true), [0x1b, 0x4f, 0x44])
    }

    func testSymbols() {
        XCTAssertEqual(TerminalKey.pipe.bytes(), Array("|".utf8))
        XCTAssertEqual(TerminalKey.tilde.bytes(), Array("~".utf8))
        XCTAssertEqual(TerminalKey.slash.bytes(), Array("/".utf8))
    }

    func testOnlyArrowsRepeat() {
        XCTAssertEqual(TerminalKey.allCases.filter(\.repeats), [.up, .down, .left, .right])
    }

    func testBarOrderCoversEveryKeyButEscape() {
        XCTAssertEqual(Set(TerminalKey.barOrder + [.escape]), Set(TerminalKey.allCases))
    }

    func testControlMapping() {
        XCTAssertEqual(TerminalControl.byte(for: "c"), 0x03)
        XCTAssertEqual(TerminalControl.byte(for: "C"), 0x03)
        XCTAssertEqual(TerminalControl.byte(for: "a"), 0x01)
        XCTAssertEqual(TerminalControl.byte(for: "z"), 0x1a)
        XCTAssertEqual(TerminalControl.byte(for: "["), 0x1b)
        XCTAssertEqual(TerminalControl.byte(for: " "), 0x00)
        XCTAssertEqual(TerminalControl.byte(for: "?"), 0x7f)
        XCTAssertNil(TerminalControl.byte(for: "1"))
        XCTAssertNil(TerminalControl.byte(for: "é"))
    }
}

final class ComputerAccessTests: XCTestCase {
    private func form(screen: Bool = true, ssh: Bool = false, screenPort: String = "5900",
                      sshPort: String = "22") -> ComputerAccessForm {
        ComputerAccessForm(name: "Box", host: "box", screenEnabled: screen, sshEnabled: ssh,
                           screenPortText: screenPort, sshPortText: sshPort)
    }

    func testBothOffCannotSave() {
        let f = form(screen: false, ssh: false)
        XCTAssertFalse(f.hasAccess)
        XCTAssertFalse(f.canSave)
    }

    func testTerminalOnlyIgnoresScreenPort() {
        let f = form(screen: false, ssh: true, screenPort: "")
        XCTAssertFalse(f.screenPortInvalid)
        XCTAssertTrue(f.canSave)
    }

    func testInvalidSSHPortBlocksOnlyWhenTerminalIsOn() {
        XCTAssertTrue(form(ssh: true, sshPort: "").sshPortInvalid)
        XCTAssertFalse(form(ssh: true, sshPort: "").canSave)
        XCTAssertTrue(form(ssh: false, sshPort: "").canSave)
        XCTAssertFalse(form(ssh: true, sshPort: "70000").canSave)
    }

    func testNameAndHostRequired() {
        var f = form()
        f.name = "  "
        XCTAssertFalse(f.canSave)
        f = form()
        f.host = ""
        XCTAssertFalse(f.canSave)
    }

    func testOSCopy() {
        XCTAssertEqual(RemoteOS.mac.usernamePrompt, "Mac Short Name")
        XCTAssertEqual(RemoteOS.linux.usernamePrompt, "Username")
        XCTAssertTrue(RemoteOS.mac.sshRequirement.contains("Remote Login"))
        XCTAssertTrue(RemoteOS.linux.sshRequirement.contains("sshd"))
        XCTAssertTrue(RemoteOS.raspberryPi.sshRequirement.contains("sshd"))
        XCTAssertTrue(RemoteOS.windows.sshRequirement.contains("OpenSSH Server"))
    }
}

final class SavedScreenTerminalTests: XCTestCase {
    func testOldLibraryEntryDecodesScreenOnTerminalOff() throws {
        // A 0.8 library entry: no terminal fields at all.
        let json = """
        {"id":"8F1C5E2A-6B3C-4D5E-9F10-111213141516","name":"Studio","host":"studio","port":5900,
         "os":"mac","username":"mike","controlMode":"touch","observeOnly":false,"sortIndex":0,
         "connectionCount":3,"knownAddresses":["10.0.0.2"],"clipboardSync":true}
        """
        let screen = try JSONDecoder().decode(SavedScreen.self, from: Data(json.utf8))
        XCTAssertTrue(screen.screenEnabled)
        XCTAssertFalse(screen.sshEnabled)
        XCTAssertEqual(screen.sshPort, 22)
        XCTAssertEqual(screen.sshUsername, "")
        XCTAssertNil(screen.sshHostKey)
        XCTAssertFalse(screen.opensTerminalOnTap)
        XCTAssertTrue(screen.clipboardSync)
    }

    func testRoundTripKeepsTerminalFields() throws {
        let screen = SavedScreen(name: "nas", host: "nas", os: .linux, username: "pi",
                                 screenEnabled: false, sshEnabled: true, sshPort: 2222,
                                 sshUsername: "admin", sshHostKey: "ssh-ed25519 AAAA")
        let decoded = try JSONDecoder().decode(SavedScreen.self, from: JSONEncoder().encode(screen))
        XCTAssertEqual(decoded, screen)
    }

    func testTerminalOnlyOpensTerminalOnTap() {
        XCTAssertTrue(SavedScreen(name: "n", host: "h", screenEnabled: false, sshEnabled: true).opensTerminalOnTap)
        XCTAssertFalse(SavedScreen(name: "n", host: "h", screenEnabled: true, sshEnabled: true).opensTerminalOnTap)
    }

    func testEffectiveSSHUsername() {
        var screen = SavedScreen(name: "n", host: "h", username: "mike", sshEnabled: true)
        XCTAssertEqual(screen.effectiveSSHUsername, "mike")
        XCTAssertEqual(screen.sshCredentialKind, .screen)
        screen.sshUsername = " admin "
        XCTAssertEqual(screen.effectiveSSHUsername, "admin")
        XCTAssertEqual(screen.sshCredentialKind, .ssh)
        // Terminal-only entries have one username; a leftover override is ignored.
        screen.screenEnabled = false
        XCTAssertEqual(screen.effectiveSSHUsername, "mike")
        XCTAssertEqual(screen.sshCredentialKind, .screen)
    }

    func testChangingHostForgetsTrust() {
        var screen = SavedScreen(name: "n", host: "old", knownAddresses: ["10.0.0.1"], sshHostKey: "ssh-ed25519 AAAA")
        screen.setHost(" OLD ")
        XCTAssertEqual(screen.host, "OLD")
        XCTAssertEqual(screen.sshHostKey, "ssh-ed25519 AAAA")
        XCTAssertEqual(screen.knownAddresses, ["10.0.0.1"])
        screen.setHost("new")
        XCTAssertNil(screen.sshHostKey)
        XCTAssertEqual(screen.knownAddresses, [])
    }

    func testCredentialKindsAreSeparate() throws {
        let store = InMemoryCredentialStore()
        let id = UUID()
        try store.setPassword("screen", for: id)
        try store.setPassword("ssh", for: id, kind: .ssh)
        XCTAssertEqual(try store.password(for: id), "screen")
        XCTAssertEqual(try store.password(for: id, kind: .ssh), "ssh")

        let copy = UUID()
        store.copyPasswords(from: id, to: copy)
        XCTAssertEqual(try store.password(for: copy, kind: .ssh), "ssh")

        try store.removeAllPasswords(for: id)
        XCTAssertNil(try store.password(for: id))
        XCTAssertNil(try store.password(for: id, kind: .ssh))
    }

    func testKeychainAccountsKeepLegacyScreenAccount() {
        let id = UUID()
        XCTAssertEqual(CredentialKind.screen.account(for: id), id.uuidString)
        XCTAssertEqual(CredentialKind.ssh.account(for: id), id.uuidString + ".ssh")
    }
}
