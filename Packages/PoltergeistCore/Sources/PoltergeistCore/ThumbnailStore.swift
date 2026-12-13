import Foundation

/// Last captured frame per saved screen, stored as one image file per screen ID. The app
/// encodes and decodes the image; this type only owns the files.
public final class ThumbnailStore: @unchecked Sendable {
    public let directory: URL
    private let fileManager = FileManager.default

    // A delayed disappear can finish *after* a second session has already opened.
    // Reserve at session start, not when a frame eventually reaches the encoder.
    public struct Capture: Sendable {
        public let screenID: UUID
        fileprivate let token = UUID()

        fileprivate init(screenID: UUID) {
            self.screenID = screenID
        }
    }

    private let lock = NSLock()
    private var latest: [UUID: UUID] = [:]
    private var written: [UUID: UUID] = [:]

    public func beginCapture(for screenID: UUID) -> Capture {
        let capture = Capture(screenID: screenID)
        lock.withLock { latest[screenID] = capture.token }
        return capture
    }

    public func isCurrent(_ capture: Capture) -> Bool {
        lock.withLock { latest[capture.screenID] == capture.token }
    }

    /// Starting a reconnect does not replace the last frame already on disk.
    /// Its publication can still be pending when the new session starts.
    public func isLastWritten(_ capture: Capture) -> Bool {
        lock.withLock { written[capture.screenID] == capture.token }
    }

    /// Validate and write as one operation relative to deletion and newer sessions.
    public func save(_ data: Data, ifCurrent capture: Capture) throws -> Bool {
        try lock.withLock {
            guard latest[capture.screenID] == capture.token else { return false }
            try write(data, for: capture.screenID)
            written[capture.screenID] = capture.token
            return true
        }
    }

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
        try lock.withLock {
            try write(data, for: screenID)
            latest[screenID] = nil
            written[screenID] = nil
        }
    }

    private func write(_ data: Data, for screenID: UUID) throws {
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
        lock.withLock {
            latest[screenID] = nil
            written[screenID] = nil
            try? fileManager.removeItem(at: url(for: screenID))
        }
    }

    /// Deletes every thumbnail whose screen is no longer in the library.
    public func removeOrphans(keeping screenIDs: Set<UUID>) {
        lock.lock()
        defer { lock.unlock() }
        latest = latest.filter { screenIDs.contains($0.key) }
        written = written.filter { screenIDs.contains($0.key) }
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
