import XCTest
import Security
@testable import PoltergeistCore

final class CredentialStoreTests: XCTestCase {
    func testMissingPasswordIsNil() throws {
        let store = InMemoryCredentialStore()
        XCTAssertNil(try store.password(for: UUID()))
    }

    func testSetGetOverwriteDelete() throws {
        let store = InMemoryCredentialStore()
        let id = UUID()
        try store.setPassword("one", for: id)
        XCTAssertEqual(try store.password(for: id), "one")
        try store.setPassword("two", for: id)
        XCTAssertEqual(try store.password(for: id), "two")
        try store.setPassword(nil, for: id)
        XCTAssertNil(try store.password(for: id))
    }

    func testPasswordsAreIsolatedPerScreen() throws {
        let store = InMemoryCredentialStore()
        let a = UUID()
        let b = UUID()
        try store.setPassword("a", for: a)
        try store.setPassword("b", for: b)
        XCTAssertEqual(try store.password(for: a), "a")
        XCTAssertEqual(try store.password(for: b), "b")
    }

    func testUsableAsCredentialStoreExistential() throws {
        let store: CredentialStore = InMemoryCredentialStore()
        let id = UUID()
        try store.setPassword("x", for: id)
        XCTAssertEqual(try store.password(for: id), "x")
    }
}


/// Synchronous synthetic storage for exercising the actual production write strategy.
private final class TestWriter: KeychainWriting, @unchecked Sendable {
    var value: Data?
    var failure: OSStatus?
    var calls: [String] = []

    func update(_ query: [String: Any], attributes: [String: Any]) -> OSStatus {
        calls.append("update")
        if let failure { return failure }
        guard value != nil else { return errSecItemNotFound }
        XCTAssertEqual(attributes[kSecAttrAccessible as String] as? String,
                       kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly as String)
        value = attributes[kSecValueData as String] as? Data
        return errSecSuccess
    }

    func add(_ attributes: [String: Any]) -> OSStatus {
        calls.append("add")
        value = attributes[kSecValueData as String] as? Data
        return errSecSuccess
    }

    func delete(_ query: [String: Any]) -> OSStatus {
        calls.append("delete")
        if let failure { return failure }
        guard value != nil else { return errSecItemNotFound }
        value = nil
        return errSecSuccess
    }
}

private struct RejectPrimary: CredentialStore {
    let items: InMemoryCredentialStore
    func password(for id: UUID, kind: CredentialKind) throws -> String? {
        try items.password(for: id, kind: kind)
    }
    func setPassword(_ password: String?, for id: UUID, kind: CredentialKind) throws {
        if kind == .screen { throw KeychainError.unexpectedStatus(errSecInteractionNotAllowed) }
        try items.setPassword(password, for: id, kind: kind)
    }
}

extension CredentialStoreTests {
    func testScreenSignInNeverPairsDifferentUsernameWithSavedPassword() {
        var screen = SavedScreen(name: "Example", host: "test.invalid", username: "main")
        XCTAssertTrue(screen.matchesScreenLogin(" main ", requiresUsername: true))
        XCTAssertFalse(screen.matchesScreenLogin("different", requiresUsername: true))
        XCTAssertFalse(screen.matchesScreenLogin("", requiresUsername: true))
        screen.username = ""
        XCTAssertFalse(screen.matchesScreenLogin("new", requiresUsername: true))
        XCTAssertTrue(screen.matchesScreenLogin("", requiresUsername: false))
    }

    func testKeychainReplacesInPlaceAndKeepsExistingValueOnFailure() throws {
        let writer = TestWriter()
        let store = KeychainCredentialStore(service: "test", writer: writer)
        let id = UUID()
        try store.setPassword("first", for: id)
        try store.setPassword("second", for: id)
        writer.failure = errSecInteractionNotAllowed
        XCTAssertThrowsError(try store.setPassword("third", for: id)) { error in
            XCTAssertEqual(error as? KeychainError, .unexpectedStatus(errSecInteractionNotAllowed))
        }
        XCTAssertEqual(writer.calls, ["update", "add", "update", "update"])
        XCTAssertEqual(writer.value, Data("second".utf8))
        XCTAssertThrowsError(try store.setPassword(nil, for: id))
        XCTAssertEqual(writer.value, Data("second".utf8))
        writer.failure = nil
        try store.setPassword(nil, for: id)
        try store.setPassword(nil, for: id)
        XCTAssertNil(writer.value)
    }

    func testEditorRemovesEachSavedLoginIndependentlyWithoutChangingIdentity() throws {
        let screen = SavedScreen(name: "Example", host: "test.invalid", username: "one",
                                 sshEnabled: true, sshUsername: "two")
        let items = InMemoryCredentialStore()
        let edit = ComputerLoginEdit(original: screen, updated: screen)
        try items.setPassword("primary", for: screen.id)
        try items.setPassword("separate", for: screen.id, kind: .ssh)
        try edit.apply(.keep, replacement: nil, removePrimary: true, in: items)
        XCTAssertNil(try items.password(for: screen.id))
        XCTAssertEqual(try items.password(for: screen.id, kind: .ssh), "separate")
        try edit.apply(.keep, replacement: nil, removePrimary: false, removeSeparateSSH: true, in: items)
        XCTAssertNil(try items.password(for: screen.id, kind: .ssh))
        try items.setPassword("primary", for: screen.id)
        try items.setPassword("separate", for: screen.id, kind: .ssh)
        try edit.apply(.keep, replacement: nil, removePrimary: false, removeSeparateSSH: true, in: items)
        XCTAssertEqual(try items.password(for: screen.id), "primary")
        XCTAssertNil(try items.password(for: screen.id, kind: .ssh))
    }

    func testSeparateRemovalAndPrimaryReplacementRollBackTogether() throws {
        let screen = SavedScreen(name: "Example", host: "test.invalid", username: "one",
                                 sshEnabled: true, sshUsername: "two")
        let items = InMemoryCredentialStore()
        let edit = ComputerLoginEdit(original: screen, updated: screen)
        try items.setPassword("primary", for: screen.id)
        try items.setPassword("separate", for: screen.id, kind: .ssh)
        XCTAssertThrowsError(try edit.apply(.keep, replacement: "new", removePrimary: false,
                                            removeSeparateSSH: true, in: items, commit: { false })) {
            XCTAssertEqual($0 as? CredentialChangeError, .commitFailed)
        }
        XCTAssertEqual(try items.password(for: screen.id), "primary")
        XCTAssertEqual(try items.password(for: screen.id, kind: .ssh), "separate")
    }

    func testEditorFailedReplacementRestoresSeparateLogin() throws {
        let screen = SavedScreen(name: "Example", host: "test.invalid", username: "one",
                                 sshEnabled: true, sshUsername: "two")
        let items = InMemoryCredentialStore()
        try items.setPassword("initial", for: screen.id)
        try items.setPassword("other", for: screen.id, kind: .ssh)
        var updated = screen
        updated.sshUsername = ""
        let edit = ComputerLoginEdit(original: screen, updated: updated)
        XCTAssertThrowsError(try edit.apply(.forget, replacement: "replacement", removePrimary: false,
                                            in: RejectPrimary(items: items)) {
            XCTFail("Must not commit the new identity")
            return true
        })
        XCTAssertEqual(try items.password(for: screen.id), "initial")
        XCTAssertEqual(try items.password(for: screen.id, kind: .ssh), "other")
    }

    func testFailedLibraryCommitRollsBackDeleteAndNewPassword() throws {
        let screen = SavedScreen(name: "Example", host: "test.invalid")
        let items = InMemoryCredentialStore()
        let edit = ComputerLoginEdit(original: screen, updated: screen)
        XCTAssertThrowsError(try edit.apply(.keep, replacement: "new", removePrimary: false,
                                            in: items, commit: { false }))
        XCTAssertNil(try items.password(for: screen.id))
        try items.setPassword("initial", for: screen.id)
        try items.setPassword("other", for: screen.id, kind: .ssh)
        XCTAssertThrowsError(try items.removeAllPasswords(for: screen.id) { false }) { error in
            XCTAssertEqual(error as? CredentialChangeError, .commitFailed)
        }
        XCTAssertEqual(try items.password(for: screen.id), "initial")
        XCTAssertEqual(try items.password(for: screen.id, kind: .ssh), "other")
    }

    func testTerminalSignInSwitchesItemsOnlyAfterSuccessfulSave() throws {
        let screen = SavedScreen(name: "Example", host: "test.invalid", username: "one", sshEnabled: true)
        let items = InMemoryCredentialStore()
        try items.setPassword("shared", for: screen.id)
        var separate = screen
        try screen.rememberTerminalLogin(username: "two", password: "other", in: items) {
            separate = $0
            return true
        }
        XCTAssertEqual(separate.sshCredentialKind, .ssh)
        XCTAssertThrowsError(try separate.rememberTerminalLogin(username: "one", password: "new",
                                                                in: items) { _ in false })
        XCTAssertEqual(try items.password(for: screen.id), "shared")
        XCTAssertEqual(try items.password(for: screen.id, kind: .ssh), "other")
        try separate.rememberTerminalLogin(username: "one", password: "new", in: items) {
            XCTAssertEqual($0.sshCredentialKind, .screen)
            return true
        }
        XCTAssertEqual(try items.password(for: screen.id), "new")
        XCTAssertNil(try items.password(for: screen.id, kind: .ssh))
    }
}
