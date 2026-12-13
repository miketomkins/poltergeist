import XCTest
@testable import PoltergeistCore

final class ComputerLoginEditTests: XCTestCase {
    private let initial = SavedScreen(name: "Example", host: "test.local", username: "main",
                                      connectionCount: 3, knownAddresses: ["192.0.2.1"],
                                      clipboardSync: true, sshEnabled: true, sshUsername: "other",
                                      sshHostKey: "example")
    private let store = InMemoryCredentialStore()

    override func setUpWithError() throws {
        try store.setPassword("first", for: initial.id)
        try store.setPassword("second", for: initial.id, kind: .ssh)
    }

    func testDuplicateCreatesCleanDraftWithoutChangingSource() throws {
        var source = initial
        source.allowsUnauthenticated = true
        let draft = source.duplicateSettings(sortIndex: 5)
        XCTAssertNotEqual(source.id, draft.id)
        XCTAssertNil(draft.sshHostKey)
        XCTAssertTrue(draft.knownAddresses.isEmpty)
        XCTAssertFalse(draft.allowsUnauthenticated)
        XCTAssertFalse(draft.clipboardSync)
        XCTAssertEqual(draft.connectionCount, 0)
        XCTAssertEqual(draft.sortIndex, 5)
        for kind in CredentialKind.allCases {
            XCTAssertNil(try store.password(for: draft.id, kind: kind))
            XCTAssertNotNil(try store.password(for: source.id, kind: kind))
        }
    }

    func testReviewIsReadOnlyUntilConfirmed() throws {
        let changes: [(inout SavedScreen) -> Void] = [
            { $0.setHost("another.local") }, { $0.port += 1 }, { $0.sshPort += 1 },
            { $0.screenEnabled = false }, { $0.sshEnabled = false }, { $0.username = "other" },
            { $0.sshUsername = "third" }, { $0.sshHostKey = nil }
        ]
        for change in changes {
            var proposed = initial
            change(&proposed)
            let edit = ComputerLoginEdit(original: initial, updated: proposed)
            XCTAssertTrue(try edit.needsReview(in: store))
            // Cancelling abandons the proposed value without applying the plan.
            XCTAssertEqual(try store.password(for: initial.id), "first")
            XCTAssertEqual(try store.password(for: initial.id, kind: .ssh), "second")
            XCTAssertEqual(initial.host, "test.local")
        }
    }

    func testCosmeticChangesDoNotPrompt() throws {
        var renamed = initial
        renamed.name = "Renamed"
        renamed.setHost(" TEST.local ")
        let edit = ComputerLoginEdit(original: initial, updated: renamed)
        XCTAssertFalse(try edit.needsReview(in: store))
    }

    func testForgetRequiresNewCredentialsForBothServices() throws {
        var updated = initial
        updated.setHost("another.local")
        let edit = ComputerLoginEdit(original: initial, updated: updated)
        try edit.apply(.forget, replacement: nil, removePrimary: false, in: store)
        XCTAssertNil(try store.password(for: updated.id))
        XCTAssertNil(try store.password(for: updated.id, kind: updated.sshCredentialKind))
        XCTAssertFalse(try edit.needsReview(in: store))
    }

    func testExplicitKeepRetainsBothSeparateLogins() throws {
        var updated = initial
        updated.sshPort = 2222
        let edit = ComputerLoginEdit(original: initial, updated: updated)
        try edit.apply(.keep, replacement: nil, removePrimary: false, in: store)
        XCTAssertEqual(try store.password(for: updated.id), "first")
        XCTAssertEqual(try store.password(for: updated.id, kind: updated.sshCredentialKind), "second")
    }

    func testSharedLoginNeverRevivesSeparateSecret() throws {
        var shared = initial
        shared.sshUsername = ""
        let edit = ComputerLoginEdit(original: initial, updated: shared)
        XCTAssertTrue(try edit.needsReview(in: store))
        try edit.apply(.keep, replacement: nil, removePrimary: false, in: store)
        XCTAssertEqual(try store.password(for: shared.id, kind: shared.sshCredentialKind), "first")
        XCTAssertNil(try store.password(for: shared.id, kind: .ssh))
        var changed = shared
        changed.username = "different"
        let next = ComputerLoginEdit(original: shared, updated: changed)
        XCTAssertTrue(try next.needsReview(in: store))
        try next.apply(.forget, replacement: "new", removePrimary: false, in: store)
        XCTAssertEqual(try store.password(for: shared.id, kind: shared.sshCredentialKind), "new")
    }
}
