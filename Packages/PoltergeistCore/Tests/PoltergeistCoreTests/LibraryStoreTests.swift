import XCTest
@testable import PoltergeistCore

@MainActor
final class LibraryStoreTests: XCTestCase {
    private func makeTempFileURL() -> URL {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("PoltergeistTests-\(UUID().uuidString)", isDirectory: true)
        addTeardownBlock {
            try? FileManager.default.removeItem(at: directory)
        }
        return directory.appendingPathComponent("library.json")
    }

    func testStartsEmptyWhenNoFile() {
        let store = LibraryStore(fileURL: makeTempFileURL())
        XCTAssertTrue(store.screens.isEmpty)
        XCTAssertTrue(store.groups.isEmpty)
    }

    func testUpsertInsertsAndReplaces() {
        let store = LibraryStore(fileURL: makeTempFileURL())
        var screen = SavedScreen(name: "A", host: "a.local")
        store.upsert(screen)
        XCTAssertEqual(store.screens.count, 1)
        screen.name = "A2"
        store.upsert(screen)
        XCTAssertEqual(store.screens.count, 1)
        XCTAssertEqual(store.screens.first?.name, "A2")
    }

    func testDeleteScreen() {
        let store = LibraryStore(fileURL: makeTempFileURL())
        let a = SavedScreen(name: "A", host: "a")
        let b = SavedScreen(name: "B", host: "b")
        store.upsert(a)
        store.upsert(b)
        store.delete(screenID: a.id)
        XCTAssertEqual(store.screens.map { $0.id }, [b.id])
    }

    func testGroupUpsertAndDeleteUngroupsScreens() {
        let store = LibraryStore(fileURL: makeTempFileURL())
        var group = ScreenGroup(name: "Home")
        store.upsert(group)
        group.name = "Home Lab"
        store.upsert(group)
        XCTAssertEqual(store.groups.count, 1)
        XCTAssertEqual(store.groups.first?.name, "Home Lab")

        let inGroup = SavedScreen(name: "In", host: "in", groupID: group.id)
        let other = SavedScreen(name: "Other", host: "other")
        store.upsert(inGroup)
        store.upsert(other)
        XCTAssertEqual(store.screens(in: group.id).count, 1)

        store.delete(groupID: group.id)
        XCTAssertTrue(store.groups.isEmpty)
        XCTAssertEqual(store.screens.count, 2)
        XCTAssertTrue(store.screens.allSatisfy { $0.groupID == nil })
        XCTAssertEqual(store.screens(in: nil).count, 2)
    }

    func testScreensInGroupSortedBySortIndexThenName() {
        let store = LibraryStore(fileURL: makeTempFileURL())
        store.upsert(SavedScreen(name: "Zed", host: "z", sortIndex: 0))
        store.upsert(SavedScreen(name: "beta", host: "b", sortIndex: 1))
        store.upsert(SavedScreen(name: "Alpha", host: "a", sortIndex: 1))
        store.upsert(SavedScreen(name: "First", host: "f", sortIndex: -1))
        let names = store.screens(in: nil).map { $0.name }
        XCTAssertEqual(names, ["First", "Zed", "Alpha", "beta"])
    }

    func testMarkConnected() {
        let store = LibraryStore(fileURL: makeTempFileURL())
        let screen = SavedScreen(name: "A", host: "a")
        store.upsert(screen)
        let date = Date(timeIntervalSince1970: 1_700_000_000)
        store.markConnected(screenID: screen.id, at: date)
        XCTAssertEqual(store.screens.first?.lastConnectedAt, date)
        store.markConnected(screenID: UUID(), at: date)
        XCTAssertEqual(store.screens.count, 1)
    }

    func testRecordAddressesReplacesAndPersists() {
        let url = makeTempFileURL()
        let store = LibraryStore(fileURL: url)
        let screen = SavedScreen(name: "A", host: "a.local", knownAddresses: ["10.0.0.1"])
        store.upsert(screen)
        store.recordAddresses(["10.0.0.9", "10.0.0.9", "FD00::1"], for: screen.id)
        XCTAssertEqual(store.screens.first?.knownAddresses, ["10.0.0.9", "fd00::1"])
        // Empty results never wipe what is known.
        store.recordAddresses([], for: screen.id)
        XCTAssertEqual(store.screens.first?.knownAddresses, ["10.0.0.9", "fd00::1"])
        // Unknown ids are ignored.
        store.recordAddresses(["1.2.3.4"], for: UUID())
        XCTAssertEqual(store.screens.count, 1)

        let reloaded = LibraryStore(fileURL: url)
        XCTAssertEqual(reloaded.screens.first?.knownAddresses, ["10.0.0.9", "fd00::1"])
    }

    func testPersistenceAcrossInstances() {
        let url = makeTempFileURL()
        let group = ScreenGroup(name: "G", sortIndex: 3)
        let screen = SavedScreen(name: "A", host: "a.local", port: 5901, os: .linux,
                                 username: "u", groupID: group.id, controlMode: .trackpad,
                                 observeOnly: true,
                                 lastConnectedAt: Date(timeIntervalSince1970: 1_700_000_000),
                                 sortIndex: 2)
        let first = LibraryStore(fileURL: url)
        first.upsert(group)
        first.upsert(screen)
        XCTAssertTrue(FileManager.default.fileExists(atPath: url.path))

        let second = LibraryStore(fileURL: url)
        XCTAssertEqual(second.screens, [screen])
        XCTAssertEqual(second.groups, [group])
    }

    func testMissingLibraryDoesNotPruneExistingPreviews() throws {
        let url = makeTempFileURL()
        let previews = ThumbnailStore(directory: url.deletingLastPathComponent())
        let id = UUID()
        try previews.save(Data([1]), for: id)
        let store = LibraryStore(fileURL: url, thumbnails: previews)
        XCTAssertNil(store.loadFailure)
        XCTAssertEqual(previews.data(for: id), Data([1]))
        XCTAssertTrue(store.upsert(SavedScreen(name: "A", host: "a")))
    }

    func testMalformedLibraryBlocksWritesAndPreservesOriginalBackupAndPreviewsOnRelaunch() throws {
        let url = makeTempFileURL()
        let previews = ThumbnailStore(directory: url.deletingLastPathComponent())
        let screen = SavedScreen(name: "A", host: "a")
        try previews.save(Data([1]), for: screen.id)
        let garbage = Data("this is not json".utf8)
        let backupURL = url.appendingPathExtension("bak")
        try garbage.write(to: url)
        try Data([9]).write(to: backupURL)

        for _ in 0..<2 {
            let store = LibraryStore(fileURL: url, thumbnails: previews)
            XCTAssertEqual(store.loadFailure, .malformed)
            XCTAssertFalse(store.upsert(screen))
            XCTAssertFalse(store.delete(screenID: screen.id))
            store.upsert(ScreenGroup(name: "Group"))
            XCTAssertTrue(store.screens.isEmpty)
            XCTAssertTrue(store.groups.isEmpty)
            XCTAssertEqual(try Data(contentsOf: url), garbage)
            XCTAssertEqual(try Data(contentsOf: backupURL), Data([9]))
            XCTAssertEqual(previews.data(for: screen.id), Data([1]))
        }
    }

    func testDuplicateRecordIDsBlockWritesAndPruning() throws {
        let url = makeTempFileURL()
        let store = LibraryStore(fileURL: url)
        let id = UUID()
        XCTAssertTrue(store.upsert(SavedScreen(name: "A", host: "a")))
        store.upsert(ScreenGroup(name: "Group"))
        try store.thumbnails.save(Data([1]), for: id)
        let original = try Data(contentsOf: url)
        for key in ["screens", "groups"] {
            var json = try XCTUnwrap(JSONSerialization.jsonObject(with: original) as? [String: Any])
            let records = try XCTUnwrap(json[key] as? [[String: Any]])
            json[key] = records + records
            let duplicate = try JSONSerialization.data(withJSONObject: json)
            try duplicate.write(to: url)
            let reopened = LibraryStore(fileURL: url)
            XCTAssertEqual(reopened.loadFailure, .malformed)
            XCTAssertFalse(reopened.delete(screenID: id))
            XCTAssertEqual(try Data(contentsOf: url), duplicate)
            XCTAssertEqual(reopened.thumbnails.data(for: id), Data([1]))
        }
    }

    func testOnlyCommittedDestinationEditsInvalidatePreviews() throws {
        let url = makeTempFileURL()
        let store = LibraryStore(fileURL: url, onSaveFailure: { _ in })
        var screen = SavedScreen(name: "A", host: "a.local")
        XCTAssertTrue(store.upsert(screen))
        let key = store.previewCacheKey(for: screen.id)
        let capture = store.thumbnails.beginCapture(for: screen.id)
        XCTAssertTrue(try store.thumbnails.save(Data([1]), ifCurrent: capture))
        screen.name = "Rename"
        screen.host = "A.local"
        XCTAssertTrue(store.upsert(screen))
        XCTAssertEqual(store.previewCacheKey(for: screen.id), key)
        XCTAssertTrue(store.thumbnails.isLastWritten(capture))

        let fm = FileManager.default
        let saved = url.appendingPathExtension("saved")
        try fm.moveItem(at: url, to: saved)
        try fm.createDirectory(at: url, withIntermediateDirectories: false)
        try Data([2]).write(to: url.appendingPathComponent("block"))
        screen.setHost("b.local")
        XCTAssertFalse(store.upsert(screen))
        XCTAssertEqual(store.previewCacheKey(for: screen.id), key)
        XCTAssertTrue(store.thumbnails.isLastWritten(capture))
        XCTAssertEqual(store.thumbnails.data(for: screen.id), Data([1]))

        try fm.removeItem(at: url)
        try fm.moveItem(at: saved, to: url)
        XCTAssertTrue(store.upsert(screen))
        let updatedKey = store.previewCacheKey(for: screen.id)
        XCTAssertNotEqual(updatedKey, key)
        XCTAssertFalse(store.thumbnails.isLastWritten(capture))
        XCTAssertFalse(try store.thumbnails.save(Data([3]), ifCurrent: capture))
        XCTAssertNil(store.thumbnails.data(for: screen.id))

        try store.thumbnails.save(Data([4]), for: updatedKey)
        screen.port += 1
        XCTAssertTrue(store.upsert(screen))
        XCTAssertNotEqual(store.previewCacheKey(for: screen.id), updatedKey)
        XCTAssertNil(store.thumbnails.data(for: updatedKey))
    }

    func testInterruptedPreviewCleanupCannotReviveOldDestinationOnRelaunch() throws {
        let url = makeTempFileURL()
        let store = LibraryStore(fileURL: url)
        var screen = SavedScreen(name: "Example", host: "a.local")
        XCTAssertTrue(store.upsert(screen))
        let old = store.previewCacheKey(for: screen.id)
        screen.setHost("b.local")
        XCTAssertTrue(store.upsert(screen))
        let current = store.previewCacheKey(for: screen.id)
        // Recreate disk state after the atomic library write but before removing the old JPEG.
        try store.thumbnails.save(Data([1]), for: old)
        let reopened = LibraryStore(fileURL: url)
        XCTAssertEqual(reopened.previewCacheKey(for: screen.id), current)
        XCTAssertNil(reopened.thumbnails.data(for: old))
        XCTAssertNil(reopened.thumbnails.data(for: current))
        try reopened.thumbnails.save(Data([2]), for: current)
        reopened.markConnected(screenID: screen.id)
        let again = LibraryStore(fileURL: url)
        XCTAssertEqual(again.thumbnails.data(for: again.previewCacheKey(for: screen.id)), Data([2]))
        XCTAssertTrue(again.delete(screenID: screen.id))
        XCTAssertNil(again.thumbnails.data(for: current))
    }

    func testRetryAfterReadFailureOnlyPrunesAfterValidSnapshot() throws {
        let url = makeTempFileURL()
        let screen = SavedScreen(name: "A", host: "a")
        let orphan = UUID()
        let original = LibraryStore(fileURL: url)
        XCTAssertTrue(original.upsert(screen))
        try original.thumbnails.save(Data([1]), for: screen.id)
        try original.thumbnails.save(Data([2]), for: orphan)

        let fm = FileManager.default
        let saved = url.appendingPathExtension("saved")
        try fm.moveItem(at: url, to: saved)
        // A directory at the file path triggers a deterministic read error.
        try fm.createDirectory(at: url, withIntermediateDirectories: false)
        let store = LibraryStore(fileURL: url)
        XCTAssertEqual(store.loadFailure, .unavailable)
        XCTAssertFalse(store.upsert(screen))
        XCTAssertEqual(store.thumbnails.data(for: orphan), Data([2]))
        try fm.removeItem(at: url)
        store.retryLoad()
        XCTAssertEqual(store.loadFailure, .unavailable)
        XCTAssertFalse(store.delete(screenID: screen.id))
        try fm.moveItem(at: saved, to: url)
        store.retryLoad()
        XCTAssertNil(store.loadFailure)
        XCTAssertEqual(store.screens, [screen])
        XCTAssertEqual(store.thumbnails.data(for: screen.id), Data([1]))
        XCTAssertNil(store.thumbnails.data(for: orphan))
        XCTAssertTrue(store.upsert(SavedScreen(name: "B", host: "b")))
        XCTAssertEqual(LibraryStore(fileURL: url).screens.count, 2)
    }

    func testFailedChangesDoNotDeletePreviewOrLeakIntoLaterSave() throws {
        let url = makeTempFileURL()
        let group = ScreenGroup(name: "G")
        let screen = SavedScreen(name: "A", host: "a", groupID: group.id)
        let store = LibraryStore(fileURL: url, onSaveFailure: { _ in })
        store.upsert(group)
        XCTAssertTrue(store.upsert(screen))
        try store.thumbnails.save(Data([1]), for: screen.id)
        let fm = FileManager.default
        let saved = url.appendingPathExtension("saved")
        try fm.moveItem(at: url, to: saved)
        try fm.createDirectory(at: url, withIntermediateDirectories: false)
        try Data([2]).write(to: url.appendingPathComponent("block"))
        let credentials = InMemoryCredentialStore()
        try credentials.setPassword("test-vnc", for: screen.id, kind: .screen)
        try credentials.setPassword("test-ssh", for: screen.id, kind: .ssh)
        XCTAssertThrowsError(try credentials.removeAllPasswords(for: screen.id) {
            store.delete(screenID: screen.id)
        }) { error in
            XCTAssertEqual(error as? CredentialChangeError, .commitFailed)
        }
        XCTAssertEqual(try credentials.password(for: screen.id, kind: .screen), "test-vnc")
        XCTAssertEqual(try credentials.password(for: screen.id, kind: .ssh), "test-ssh")
        XCTAssertTrue(store.saveFailed)
        XCTAssertEqual(store.thumbnails.data(for: screen.id), Data([1]))
        store.dismissSaveFailure()
        XCTAssertFalse(store.saveFailed)
        store.delete(groupID: group.id)
        store.markConnected(screenID: screen.id)
        store.recordAddresses(["192.0.2.1"], for: screen.id)
        XCTAssertTrue(store.saveFailed)
        XCTAssertEqual(store.screens, [screen])
        XCTAssertEqual(store.groups, [group])
        try fm.removeItem(at: url)
        try fm.moveItem(at: saved, to: url)
        XCTAssertEqual(LibraryStore(fileURL: url).screens, [screen])
        XCTAssertTrue(store.upsert(SavedScreen(name: "B", host: "b")))
        XCTAssertFalse(store.saveFailed)
        XCTAssertEqual(LibraryStore(fileURL: url).screens.first, screen)
    }
}
