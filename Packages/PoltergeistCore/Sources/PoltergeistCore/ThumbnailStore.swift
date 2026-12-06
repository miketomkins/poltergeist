import Foundation

/// Last captured frame per saved screen, stored as one image file per screen ID. The app
/// encodes and decodes the image; this type only owns the files.
public final class ThumbnailStore: @unchecked Sendable {
    public let directory: URL
    private let fileManager = FileManager.default

    public init(directory: URL? = nil) {
        self.directory = directory ?? ThumbnailStore.defaultDirectory()
    }

    public func url(for screenID: UUID) -> URL {
        directory.appendingPathComponent("\(screenID.uuidString).jpg", isDirectory: false)
    }

    public func data(for screenID: UUID) -> Data? {
        try? Data(contentsOf: url(for: screenID))
    }

    public func save(_ data: Data, for screenID: UUID) throws {
        try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        try data.write(to: url(for: screenID), options: StorageProtection.writeOptions)
    }

    /// Raises thumbnails written by older builds to complete file protection.
    public func protectExistingFiles() {
        guard let files = try? fileManager.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil) else {
            return
        }
        for file in files where file.pathExtension == "jpg" {
            StorageProtection.protectExisting(file)
        }
    }

    public func delete(for screenID: UUID) {
        try? fileManager.removeItem(at: url(for: screenID))
    }

    /// Deletes every thumbnail whose screen is no longer in the library.
    public func removeOrphans(keeping screenIDs: Set<UUID>) {
        guard let files = try? fileManager.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil) else {
            return
        }
        for file in files where file.pathExtension == "jpg" {
            let name = file.deletingPathExtension().lastPathComponent
            if let id = UUID(uuidString: name), !screenIDs.contains(id) {
                try? fileManager.removeItem(at: file)
            }
        }
    }

    private static func defaultDirectory() -> URL {
        let base = (try? FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                                 appropriateFor: nil, create: true))
            ?? FileManager.default.temporaryDirectory
        return base
            .appendingPathComponent("Poltergeist", isDirectory: true)
            .appendingPathComponent("Thumbnails", isDirectory: true)
    }
}
