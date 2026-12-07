import XCTest
@testable import PoltergeistCore

/// Connection count, sort orders, layout and thumbnail storage for the library card grid (#6).
@MainActor
final class LibraryCardTests: XCTestCase {
    private func makeTempDirectory() -> URL {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("PoltergeistCardTests-\(UUID().uuidString)", isDirectory: true)
        addTeardownBlock {
            try? FileManager.default.removeItem(at: directory)
        }
        return directory
    }

    // MARK: Connection count

    func testLegacyScreenWithoutConnectionCountStillDecodes() throws {
        // A library.json written by 0.1.x has no connectionCount key. It must still load,
        // otherwise the store would move the whole library aside as corrupt.
        let json = """
        {"id":"6B1A3E2C-6E0C-4F43-9C7A-1D2E3F405060","name":"Studio","host":"studio.local",
         "port":5900,"os":"mac","username":"mike","controlMode":"touch","observeOnly":false,
         "sortIndex":3}
        """
        let screen = try JSONDecoder().decode(SavedScreen.self, from: Data(json.utf8))
        XCTAssertEqual(screen.name, "Studio")
        XCTAssertEqual(screen.sortIndex, 3)
        XCTAssertEqual(screen.connectionCount, 0)
        XCTAssertNil(screen.lastConnectedAt)
    }

    func testLegacyLibraryFileLoadsWithoutBeingMovedAside() throws {
        let directory = makeTempDirectory()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let fileURL = directory.appendingPathComponent("library.json")
        let json = """
        {"groups":[],"screens":[{"id":"6B1A3E2C-6E0C-4F43-9C7A-1D2E3F405060","name":"Studio",
         "host":"studio.local","port":5900,"os":"mac","username":"","controlMode":"touch",
         "observeOnly":false,"sortIndex":0,"lastConnectedAt":"2026-12-01T10:00:00Z"}]}
        """
        try Data(json.utf8).write(to: fileURL)

        let store = LibraryStore(fileURL: fileURL, thumbnails: ThumbnailStore(directory: directory))
        XCTAssertEqual(store.screens.map(\.name), ["Studio"])
        XCTAssertEqual(store.screens.first?.connectionCount, 0)
        XCTAssertEqual(store.screens.first?.clipboardSync, false)
        XCTAssertFalse(FileManager.default.fileExists(atPath: fileURL.appendingPathExtension("bak").path))
    }

    func testConnectionCountRoundTrips() throws {
        var screen = SavedScreen(name: "A", host: "a")
        screen.connectionCount = 7
        let data = try JSONEncoder().encode(screen)
        XCTAssertEqual(try JSONDecoder().decode(SavedScreen.self, from: data).connectionCount, 7)
    }

    func testMarkConnectedIncrementsCountAndPersists() {
        let directory = makeTempDirectory()
        let fileURL = directory.appendingPathComponent("library.json")
        let thumbnails = ThumbnailStore(directory: directory.appendingPathComponent("Thumbnails"))
        let store = LibraryStore(fileURL: fileURL, thumbnails: thumbnails)
        let screen = SavedScreen(name: "A", host: "a")
        store.upsert(screen)

        store.markConnected(screenID: screen.id)
        store.markConnected(screenID: screen.id)
        XCTAssertEqual(store.screens.first?.connectionCount, 2)
        XCTAssertNotNil(store.screens.first?.lastConnectedAt)

        let reloaded = LibraryStore(fileURL: fileURL, thumbnails: thumbnails)
        XCTAssertEqual(reloaded.screens.first?.connectionCount, 2)
    }

    // MARK: Sort orders

    private let early = Date(timeIntervalSince1970: 1_000)
    private let late = Date(timeIntervalSince1970: 2_000)

    private func sample() -> [SavedScreen] {
        [
            SavedScreen(name: "charlie", host: "c", lastConnectedAt: early, sortIndex: 0, connectionCount: 5),
            SavedScreen(name: "Alpha", host: "a", lastConnectedAt: nil, sortIndex: 2, connectionCount: 0),
            SavedScreen(name: "bravo", host: "b", lastConnectedAt: late, sortIndex: 1, connectionCount: 5),
            SavedScreen(name: "Delta", host: "d", lastConnectedAt: nil, sortIndex: 1, connectionCount: 1),
        ]
    }

    func testSortByNameIsCaseInsensitive() {
        XCTAssertEqual(LibrarySortOrder.name.sorted(sample()).map(\.name),
                       ["Alpha", "bravo", "charlie", "Delta"])
    }

    func testSortByLastConnectedPutsNeverConnectedLastByName() {
        XCTAssertEqual(LibrarySortOrder.lastConnected.sorted(sample()).map(\.name),
                       ["bravo", "charlie", "Alpha", "Delta"])
    }

    func testSortByConnectionCountBreaksTiesByName() {
        XCTAssertEqual(LibrarySortOrder.connectionCount.sorted(sample()).map(\.name),
                       ["bravo", "charlie", "Delta", "Alpha"])
    }

    func testCustomOrderUsesSortIndexThenName() {
        XCTAssertEqual(LibrarySortOrder.custom.sorted(sample()).map(\.name),
                       ["charlie", "bravo", "Delta", "Alpha"])
    }

    func testScreensInGroupHonoursSortOrder() {
        let store = LibraryStore(fileURL: makeTempDirectory().appendingPathComponent("library.json"),
                                 thumbnails: ThumbnailStore(directory: makeTempDirectory()))
        sample().forEach { store.upsert($0) }
        XCTAssertEqual(store.screens(in: nil, sortedBy: .name).map(\.name), ["Alpha", "bravo", "charlie", "Delta"])
        XCTAssertEqual(store.screens(in: nil).map(\.name), ["charlie", "bravo", "Delta", "Alpha"])
    }

    func testSortOrderAndLayoutHaveStableRawValues() {
        // These raw values are persisted in user defaults.
        XCTAssertEqual(LibrarySortOrder.allCases.map(\.rawValue),
                       ["name", "lastConnected", "connectionCount", "custom"])
        XCTAssertEqual(LibraryLayout.allCases.map(\.rawValue), ["grid", "list"])
        XCTAssertEqual(LibrarySortOrder(rawValue: "bogus") ?? .custom, .custom)
    }

    // MARK: Thumbnails

    func testThumbnailSaveLoadAndDelete() throws {
        let thumbnails = ThumbnailStore(directory: makeTempDirectory())
        let id = UUID()
        XCTAssertNil(thumbnails.data(for: id))
        try thumbnails.save(Data([1, 2, 3]), for: id)
        XCTAssertEqual(thumbnails.data(for: id), Data([1, 2, 3]))
        try thumbnails.save(Data([4]), for: id)
        XCTAssertEqual(thumbnails.data(for: id), Data([4]))
        thumbnails.delete(for: id)
        XCTAssertNil(thumbnails.data(for: id))
    }

    func testDeletingScreenDeletesItsThumbnailOnly() throws {
        let directory = makeTempDirectory()
        let thumbnails = ThumbnailStore(directory: directory.appendingPathComponent("Thumbnails"))
        let store = LibraryStore(fileURL: directory.appendingPathComponent("library.json"), thumbnails: thumbnails)
        let a = SavedScreen(name: "A", host: "a")
        let b = SavedScreen(name: "B", host: "b")
        store.upsert(a)
        store.upsert(b)
        try thumbnails.save(Data([1]), for: a.id)
        try thumbnails.save(Data([2]), for: b.id)

        store.delete(screenID: a.id)
        XCTAssertNil(thumbnails.data(for: a.id))
        XCTAssertEqual(thumbnails.data(for: b.id), Data([2]))
    }

    func testOrphanedThumbnailsAreRemovedOnLoad() throws {
        let directory = makeTempDirectory()
        let thumbnails = ThumbnailStore(directory: directory.appendingPathComponent("Thumbnails"))
        let fileURL = directory.appendingPathComponent("library.json")
        let store = LibraryStore(fileURL: fileURL, thumbnails: thumbnails)
        let kept = SavedScreen(name: "Kept", host: "k")
        store.upsert(kept)
        try thumbnails.save(Data([1]), for: kept.id)
        let orphan = UUID()
        try thumbnails.save(Data([9]), for: orphan)

        _ = LibraryStore(fileURL: fileURL, thumbnails: thumbnails)
        XCTAssertEqual(thumbnails.data(for: kept.id), Data([1]))
        XCTAssertNil(thumbnails.data(for: orphan))
    }
}
