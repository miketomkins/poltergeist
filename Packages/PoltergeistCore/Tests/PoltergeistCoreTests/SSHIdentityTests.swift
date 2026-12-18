import XCTest
@testable import PoltergeistCore

/// #94: choosing Password or an SSH key per computer. Synthetic public keys only.
@MainActor
final class SSHIdentityTests: XCTestCase {
    private let keyA = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAINUDgvthkMaTPeBRS1+PCa//uYPK7LLEbhALGwdEpEXk"

    private func makeURL() -> URL {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("PoltergeistIdentity-\(UUID().uuidString)", isDirectory: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        return directory.appendingPathComponent("library.json")
    }

    func testOlderEntriesDecodeAsPassword() throws {
        let json = #"""
        {"id":"\#(UUID().uuidString)","name":"Old","host":"old.invalid","port":5900,"os":"linux",
         "username":"qa","controlMode":"touch","observeOnly":false,"sortIndex":0,
         "sshEnabled":true,"sshHostKey":"\#(keyA)"}
        """#
        let screen = try JSONDecoder().decode(SavedScreen.self, from: Data(json.utf8))
        XCTAssertNil(screen.sshIdentityKey)
        XCTAssertEqual(LibraryStore(fileURL: makeURL()).sshIdentityState(for: screen), .password)
    }

    func testChoiceSurvivesSaveAndRelaunch() throws {
        let url = makeURL()
        let store = LibraryStore(fileURL: url)
        let record = try store.importSSHKey(name: "Laptop", publicKey: keyA, material: Data([1]),
                                            origin: .imported, into: InMemorySSHKeyStore())
        let screen = SavedScreen(name: "Box", host: "box.invalid", screenEnabled: false, sshEnabled: true,
                                 sshIdentityKey: keyA + " comment")
        XCTAssertTrue(store.upsert(screen))
        let reloaded = LibraryStore(fileURL: url)
        let saved = try XCTUnwrap(reloaded.screens.first)
        XCTAssertEqual(saved.sshIdentityKey, keyA + " comment")
        XCTAssertEqual(reloaded.sshIdentityState(for: saved), .key(record), "matched by key, not comment")
    }

    func testOneKeyServesTerminalOnlyAndDualServiceComputers() throws {
        let store = LibraryStore(fileURL: makeURL())
        let record = try store.importSSHKey(name: "Laptop", publicKey: keyA, material: Data([1]),
                                            origin: .imported, into: InMemorySSHKeyStore())
        let linux = SavedScreen(name: "b-linux", host: "l.invalid", screenEnabled: false, sshEnabled: true,
                                sshIdentityKey: keyA)
        let mac = SavedScreen(name: "a-mac", host: "m.invalid", screenEnabled: true, sshEnabled: true,
                              sshIdentityKey: keyA)
        let other = SavedScreen(name: "c-pw", host: "p.invalid", sshEnabled: true)
        [linux, mac, other].forEach { store.upsert($0) }
        XCTAssertEqual(store.computers(using: record).map(\.name), ["a-mac", "b-linux"])
        XCTAssertEqual(store.sshIdentityState(for: other), .password)
    }

    func testDeletedKeyIsReportedMissingNotPasswordAndReimportRestoresIt() throws {
        let store = LibraryStore(fileURL: makeURL())
        let keys = InMemorySSHKeyStore()
        let record = try store.importSSHKey(name: "Laptop", publicKey: keyA, material: Data([1]),
                                            origin: .imported, into: keys)
        let screen = SavedScreen(name: "Box", host: "box.invalid", sshEnabled: true, sshIdentityKey: keyA)
        store.upsert(screen)
        try store.deleteSSHKey(id: record.id, from: keys)
        let state = store.sshIdentityState(for: screen)
        XCTAssertEqual(state, .missing(publicKey: keyA))
        XCTAssertEqual(state.missingFingerprint, OpenSSHPublicKey(keyA)?.sha256Fingerprint)
        XCTAssertEqual(store.screens.first?.sshIdentityKey, keyA, "the reference is kept")
        let again = try store.importSSHKey(name: "Laptop", publicKey: keyA, material: Data([1]),
                                           origin: .imported, into: keys)
        XCTAssertEqual(store.sshIdentityState(for: screen), .key(again))
    }

    func testDuplicateStartsWithoutTheKeyChoice() {
        let screen = SavedScreen(name: "Box", host: "box.invalid", sshEnabled: true, sshIdentityKey: keyA)
        XCTAssertNil(screen.duplicateSettings(sortIndex: 1).sshIdentityKey)
    }
}
