import XCTest
import Security
@testable import PoltergeistCore

/// Synthetic public keys only; "material" is random bytes, never a real private key.
@MainActor
final class SSHKeyStoreTests: XCTestCase {
    private let keyA = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAINUDgvthkMaTPeBRS1+PCa//uYPK7LLEbhALGwdEpEXk"
    private let keyB = "ecdsa-sha2-nistp256 AAAAE2VjZHNhLXNoYTItbmlzdHAyNTYAAAAIbmlzdHAyNTYAAABBBEmKSENjQEezOmxkZMy7opKgwFB9nkt5YRrYMjNuG5N87uRgg6CLrbo5wAdT/y6v0mKV0U2w0WZ2YB/++Tpockg="

    private func makeURL() -> URL {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("PoltergeistKeyTests-\(UUID().uuidString)", isDirectory: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        return directory.appendingPathComponent("library.json")
    }

    /// Makes the next library write fail; returns a closure that restores it.
    private func blockWrites(at url: URL) throws -> () throws -> Void {
        let fm = FileManager.default
        let saved = url.appendingPathExtension("saved")
        try fm.moveItem(at: url, to: saved)
        try fm.createDirectory(at: url, withIntermediateDirectories: false)
        return {
            try fm.removeItem(at: url)
            try fm.moveItem(at: saved, to: url)
        }
    }

    func testImportStoresMaterialAndPersistsOnlyPublicData() throws {
        let url = makeURL()
        let store = LibraryStore(fileURL: url)
        let keys = InMemorySSHKeyStore()
        let material = Data((0..<32).map { _ in UInt8.random(in: 0...255) })
        let record = try store.importSSHKey(name: "  Laptop  ", publicKey: keyA + " comment",
                                            material: material, origin: .imported, into: keys)
        XCTAssertEqual(record.name, "Laptop")
        XCTAssertEqual(record.publicKey, keyA, "the file's comment is dropped")
        XCTAssertEqual(record.displayType, "ED25519")
        XCTAssertEqual(record.fingerprint, OpenSSHPublicKey(keyA)?.sha256Fingerprint)
        XCTAssertEqual(try keys.material(for: record.id), material)

        let reloaded = LibraryStore(fileURL: url)
        XCTAssertEqual(reloaded.sshKeys, [record])
        let file = try Data(contentsOf: url)
        XCTAssertNil(file.range(of: material), "private bytes must never reach library.json")
        XCTAssertNil(file.range(of: Data(material.base64EncodedString().utf8)))
    }

    func testSameKeyCannotBeImportedTwiceEvenWithADifferentComment() throws {
        let store = LibraryStore(fileURL: makeURL())
        let keys = InMemorySSHKeyStore()
        try store.importSSHKey(name: "One", publicKey: keyA, material: Data([1]), origin: .imported, into: keys)
        XCTAssertThrowsError(try store.importSSHKey(name: "Two", publicKey: keyA + " other@host",
                                                    material: Data([2]), origin: .imported, into: keys)) {
            XCTAssertEqual($0 as? SSHKeyImportError, .duplicate(existingName: "One"))
        }
        XCTAssertEqual(store.sshKeys.count, 1)
        XCTAssertEqual(try keys.storedKeyIDs().count, 1)
        XCTAssertEqual(store.sshKey(withPublicKey: keyA + " x")?.name, "One")
        XCTAssertNil(store.sshKey(withPublicKey: keyB))
    }

    func testEmptyNameIsRefusedWithoutWritingAnything() {
        let store = LibraryStore(fileURL: makeURL())
        let keys = InMemorySSHKeyStore()
        XCTAssertThrowsError(try store.importSSHKey(name: " ", publicKey: keyA, material: Data([1]),
                                                    origin: .imported, into: keys)) {
            XCTAssertEqual($0 as? SSHKeyImportError, .emptyName)
        }
        XCTAssertTrue(store.sshKeys.isEmpty)
        XCTAssertEqual(try keys.storedKeyIDs(), [])
    }

    func testKeychainFailureSavesNothingAndKeepsExistingKeys() throws {
        let store = LibraryStore(fileURL: makeURL())
        let good = InMemorySSHKeyStore()
        let existing = try store.importSSHKey(name: "Kept", publicKey: keyA, material: Data([7]),
                                              origin: .imported, into: good)
        XCTAssertThrowsError(try store.importSSHKey(name: "New", publicKey: keyB, material: Data([8]),
                                                    origin: .imported, into: FailingKeyStore(base: good))) {
            XCTAssertEqual($0 as? SSHKeyImportError, .keychainFailed)
        }
        XCTAssertEqual(store.sshKeys, [existing])
        XCTAssertEqual(try good.material(for: existing.id), Data([7]))
    }

    func testLibraryFailureRemovesTheNewKeychainItemAndKeepsExistingKeys() throws {
        let url = makeURL()
        let store = LibraryStore(fileURL: url, onSaveFailure: { _ in })
        let keys = InMemorySSHKeyStore()
        let existing = try store.importSSHKey(name: "Kept", publicKey: keyA, material: Data([7]),
                                              origin: .imported, into: keys)
        let restore = try blockWrites(at: url)
        XCTAssertThrowsError(try store.importSSHKey(name: "New", publicKey: keyB, material: Data([8]),
                                                    origin: .generated, into: keys)) {
            XCTAssertEqual($0 as? SSHKeyImportError, .librarySaveFailed)
        }
        XCTAssertEqual(store.sshKeys, [existing])
        XCTAssertEqual(try keys.storedKeyIDs(), [existing.id], "the failed import's bytes were removed")
        XCTAssertFalse(store.saveFailed, "the import sheet reports this, not the library banner")
        try restore()
        XCTAssertEqual(LibraryStore(fileURL: url).sshKeys, [existing])
    }

    func testDeleteRemovesRecordThenMaterialAndFailedDeleteKeepsTheKey() throws {
        let url = makeURL()
        let store = LibraryStore(fileURL: url, onSaveFailure: { _ in })
        let keys = InMemorySSHKeyStore()
        let record = try store.importSSHKey(name: "Laptop", publicKey: keyA, material: Data([7]),
                                            origin: .imported, into: keys)

        let restore = try blockWrites(at: url)
        XCTAssertThrowsError(try store.deleteSSHKey(id: record.id, from: keys)) {
            XCTAssertEqual($0 as? SSHKeyDeleteError, .librarySaveFailed)
        }
        XCTAssertEqual(store.sshKeys, [record])
        XCTAssertEqual(try keys.material(for: record.id), Data([7]))
        try restore()

        try store.deleteSSHKey(id: record.id, from: keys)
        XCTAssertTrue(store.sshKeys.isEmpty)
        XCTAssertNil(try keys.material(for: record.id))
        XCTAssertTrue(LibraryStore(fileURL: url).sshKeys.isEmpty)
    }

    func testReimportingADeletedKeyIsFoundByItsPublicKey() throws {
        let store = LibraryStore(fileURL: makeURL())
        let keys = InMemorySSHKeyStore()
        let first = try store.importSSHKey(name: "Laptop", publicKey: keyA, material: Data([7]),
                                           origin: .imported, into: keys)
        try store.deleteSSHKey(id: first.id, from: keys)
        XCTAssertNil(store.sshKey(withPublicKey: keyA))
        let again = try store.importSSHKey(name: "Laptop", publicKey: keyA, material: Data([7]),
                                           origin: .imported, into: keys)
        XCTAssertNotEqual(again.id, first.id)
        XCTAssertEqual(store.sshKey(withPublicKey: keyA)?.id, again.id)
    }

    func testRenameKeepsTheKeyAndRejectsEmptyNames() throws {
        let url = makeURL()
        let store = LibraryStore(fileURL: url)
        let keys = InMemorySSHKeyStore()
        let record = try store.importSSHKey(name: "Old", publicKey: keyA, material: Data([7]),
                                            origin: .imported, into: keys)
        XCTAssertFalse(store.renameSSHKey(id: record.id, to: "  "))
        XCTAssertTrue(store.renameSSHKey(id: record.id, to: " New "))
        XCTAssertEqual(LibraryStore(fileURL: url).sshKeys.first?.name, "New")
        XCTAssertEqual(try keys.material(for: record.id), Data([7]))
    }

    func testOrphanedMaterialIsRemovedOnlyWhileTheLibraryIsReadable() throws {
        let url = makeURL()
        let store = LibraryStore(fileURL: url)
        let keys = InMemorySSHKeyStore()
        let record = try store.importSSHKey(name: "Kept", publicKey: keyA, material: Data([7]),
                                            origin: .imported, into: keys)
        let orphan = UUID()
        try keys.setMaterial(Data([9]), for: orphan)

        try Data("not json".utf8).write(to: url)
        let unreadable = LibraryStore(fileURL: url)
        XCTAssertNotNil(unreadable.loadFailure)
        unreadable.removeOrphanedSSHKeys(in: keys)
        XCTAssertEqual(Set(try keys.storedKeyIDs()), [record.id, orphan], "never sweep without a library")

        store.removeOrphanedSSHKeys(in: keys)
        XCTAssertEqual(try keys.storedKeyIDs(), [record.id])
    }

    func testOlderLibrariesWithoutKeysStillLoad() throws {
        let url = makeURL()
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(),
                                                withIntermediateDirectories: true)
        try Data(#"{"groups":[],"screens":[]}"#.utf8).write(to: url)
        let store = LibraryStore(fileURL: url)
        XCTAssertNil(store.loadFailure)
        XCTAssertTrue(store.sshKeys.isEmpty)
    }

    func testDuplicateKeyIDsMarkTheLibraryMalformed() throws {
        let url = makeURL()
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(),
                                                withIntermediateDirectories: true)
        let id = UUID().uuidString
        let record = #"{"id":"\#(id)","name":"x","publicKey":"\#(keyA)","origin":"imported","createdAt":"2026-12-01T00:00:00Z"}"#
        try Data(#"{"groups":[],"screens":[],"sshKeys":[\#(record),\#(record)]}"#.utf8).write(to: url)
        XCTAssertEqual(LibraryStore(fileURL: url).loadFailure, .malformed)
    }

    func testKeychainStoreAddsThisDeviceOnlyItemsUnderItsOwnService() throws {
        let writer = RecordingWriter()
        let store = KeychainSSHKeyStore(service: "test.keys", writer: writer)
        let id = UUID()
        try store.setMaterial(Data([1, 2]), for: id)
        let added = try XCTUnwrap(writer.added.first)
        XCTAssertEqual(added[kSecAttrService as String] as? String, "test.keys")
        XCTAssertEqual(added[kSecAttrAccount as String] as? String, id.uuidString)
        XCTAssertEqual(added[kSecAttrAccessible as String] as? String,
                       kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly as String)
        XCTAssertNil(added[kSecAttrSynchronizable as String])
        writer.failure = errSecDuplicateItem
        XCTAssertThrowsError(try store.setMaterial(Data([3]), for: id))
        writer.failure = nil
        try store.setMaterial(nil, for: id)
        XCTAssertEqual(writer.deleted, 1)
    }
}

private struct FailingKeyStore: SSHKeyMaterialStore {
    let base: InMemorySSHKeyStore
    func material(for keyID: UUID) throws -> Data? { try base.material(for: keyID) }
    func setMaterial(_ material: Data?, for keyID: UUID) throws {
        throw KeychainError.unexpectedStatus(errSecInteractionNotAllowed)
    }
    func storedKeyIDs() throws -> [UUID] { try base.storedKeyIDs() }
}

private final class RecordingWriter: KeychainWriting, @unchecked Sendable {
    var added: [[String: Any]] = []
    var deleted = 0
    var failure: OSStatus?

    func update(_ query: [String: Any], attributes: [String: Any]) -> OSStatus { errSecUnimplemented }
    func add(_ attributes: [String: Any]) -> OSStatus {
        if let failure { return failure }
        added.append(attributes)
        return errSecSuccess
    }
    func delete(_ query: [String: Any]) -> OSStatus {
        deleted += 1
        return errSecSuccess
    }
}
