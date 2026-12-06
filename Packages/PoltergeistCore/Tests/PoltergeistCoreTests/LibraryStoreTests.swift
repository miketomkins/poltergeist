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

    func testCorruptFileIsMovedToBackupAndStoreStartsEmpty() throws {
        let url = makeTempFileURL()
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(),
                                                withIntermediateDirectories: true)
        let garbage = Data("this is not json".utf8)
        try garbage.write(to: url)

        let store = LibraryStore(fileURL: url)
        XCTAssertTrue(store.screens.isEmpty)
        XCTAssertTrue(store.groups.isEmpty)

        let backupURL = url.deletingLastPathComponent().appendingPathComponent("library.json.bak")
        XCTAssertTrue(FileManager.default.fileExists(atPath: backupURL.path))
        XCTAssertEqual(try Data(contentsOf: backupURL), garbage)
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))

        store.upsert(SavedScreen(name: "New", host: "new"))
        let reloaded = LibraryStore(fileURL: url)
        XCTAssertEqual(reloaded.screens.count, 1)
    }
}
