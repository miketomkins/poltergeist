import XCTest
import Security
@testable import PoltergeistCore

final class KeychainAttributeTests: XCTestCase {
    private let store = KeychainCredentialStore(service: "test.service")

    func testNewItemsAreThisDeviceOnly() {
        let id = UUID()
        let attributes = store.addAttributes(password: "secret", for: id)
        XCTAssertEqual(attributes[kSecAttrAccessible as String] as? String,
                       kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly as String)
        XCTAssertEqual(attributes[kSecAttrService as String] as? String, "test.service")
        XCTAssertEqual(attributes[kSecAttrAccount as String] as? String, id.uuidString)
        XCTAssertEqual(attributes[kSecValueData as String] as? Data, Data("secret".utf8))
    }

    func testMigrationMatchesEveryItemOfTheServiceAndSetsThisDeviceOnly() {
        let query = store.migrationQuery()
        XCTAssertEqual(query[kSecClass as String] as? String, kSecClassGenericPassword as String)
        XCTAssertEqual(query[kSecAttrService as String] as? String, "test.service")
        // No account and no accessibility filter: every existing item of this service is updated,
        // whatever class it was saved with.
        XCTAssertNil(query[kSecAttrAccount as String])
        XCTAssertNil(query[kSecAttrAccessible as String])

        let update = store.migrationAttributes()
        XCTAssertEqual(update.count, 1)
        XCTAssertEqual(update[kSecAttrAccessible as String] as? String,
                       kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly as String)
    }

    func testReadQueryDoesNotFilterOnAccessibility() {
        // Items saved by older builds (AfterFirstUnlock) must still be found before migration.
        let query = store.readQuery(for: UUID())
        XCTAssertNil(query[kSecAttrAccessible as String])
        XCTAssertEqual(query[kSecReturnData as String] as? Bool, true)
    }
}

@MainActor
final class StorageProtectionTests: XCTestCase {
    private func makeTempDirectory() -> URL {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("PoltergeistProtection-\(UUID().uuidString)", isDirectory: true)
        addTeardownBlock {
            try? FileManager.default.removeItem(at: directory)
        }
        return directory
    }

    func testWriteOptionsAreAtomicWithCompleteProtection() {
        XCTAssertTrue(StorageProtection.writeOptions.contains(.atomic))
        XCTAssertTrue(StorageProtection.writeOptions.contains(.completeFileProtection))
    }

    func testThumbnailSaveRoundTripsWithProtectedWrite() throws {
        let thumbnails = ThumbnailStore(directory: makeTempDirectory())
        let id = UUID()
        let data = Data([0xFF, 0xD8, 0xFF, 0x00, 0x01])
        try thumbnails.save(data, for: id)
        XCTAssertEqual(thumbnails.data(for: id), data)
    }

    func testLibrarySaveFailureIsReported() throws {
        let directory = makeTempDirectory()
        // A plain file where the library's directory should be makes every save fail.
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let blocker = directory.appendingPathComponent("blocked")
        let fileURL = blocker.appendingPathComponent("library.json")

        var failures: [String] = []
        let store = LibraryStore(fileURL: fileURL,
                                 thumbnails: ThumbnailStore(directory: directory.appendingPathComponent("Thumbs")),
                                 onSaveFailure: { failures.append($0) })
        try Data("x".utf8).write(to: blocker)
        XCTAssertFalse(store.upsert(SavedScreen(name: "Mac", host: "mac.local", username: "mike")))

        XCTAssertEqual(failures.count, 1)
        XCTAssertTrue(store.screens.isEmpty, "unwritten changes must not be published")
        // The report describes the failure without echoing library contents.
        XCTAssertFalse(failures[0].contains("mac.local"))
        XCTAssertFalse(failures[0].contains("mike"))
    }

    func testSuccessfulSaveReportsNothing() {
        let fileURL = makeTempDirectory().appendingPathComponent("library.json")
        var failures: [String] = []
        let store = LibraryStore(fileURL: fileURL, onSaveFailure: { failures.append($0) })
        store.upsert(SavedScreen(name: "Mac", host: "mac.local"))
        XCTAssertTrue(failures.isEmpty)
        XCTAssertTrue(FileManager.default.fileExists(atPath: fileURL.path))
    }

    func testProtectExistingIsSafeOnMissingAndPresentFiles() throws {
        let directory = makeTempDirectory()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let file = directory.appendingPathComponent("a.jpg")
        try Data([1, 2, 3]).write(to: file)
        StorageProtection.protectExisting(file)
        StorageProtection.protectExisting(directory.appendingPathComponent("missing.jpg"))
        XCTAssertEqual(try Data(contentsOf: file), Data([1, 2, 3]))

        let thumbnails = ThumbnailStore(directory: directory)
        thumbnails.protectExistingFiles()
        XCTAssertEqual(try Data(contentsOf: file), Data([1, 2, 3]))
    }
}
