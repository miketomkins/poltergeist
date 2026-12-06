import Foundation
import Observation

@MainActor
@Observable
public final class LibraryStore {
    public private(set) var screens: [SavedScreen] = []
    public private(set) var groups: [ScreenGroup] = []

    private let fileURL: URL
    public let thumbnails: ThumbnailStore
    /// Called with a short description when the library can't be written. It never contains
    /// library contents (hosts, usernames).
    private let onSaveFailure: (String) -> Void

    private struct Snapshot: Codable {
        var screens: [SavedScreen]
        var groups: [ScreenGroup]
    }

    public init(fileURL: URL? = nil, thumbnails: ThumbnailStore? = nil,
                onSaveFailure: ((String) -> Void)? = nil) {
        if let fileURL = fileURL {
            self.fileURL = fileURL
        } else {
            self.fileURL = LibraryStore.defaultFileURL()
        }
        self.thumbnails = thumbnails
            ?? ThumbnailStore(directory: self.fileURL.deletingLastPathComponent()
                .appendingPathComponent("Thumbnails", isDirectory: true))
        self.onSaveFailure = onSaveFailure ?? { message in
            StorageProtection.logger.error("Library save failed: \(message, privacy: .public)")
        }
        load()
        StorageProtection.protectExisting(self.fileURL)
        self.thumbnails.removeOrphans(keeping: Set(screens.map(\.id)))
        self.thumbnails.protectExistingFiles()
    }

    public func upsert(_ screen: SavedScreen) {
        if let index = screens.firstIndex(where: { $0.id == screen.id }) {
            screens[index] = screen
        } else {
            screens.append(screen)
        }
        save()
    }

    public func delete(screenID: UUID) {
        screens.removeAll { $0.id == screenID }
        thumbnails.delete(for: screenID)
        save()
    }

    public func upsert(_ group: ScreenGroup) {
        if let index = groups.firstIndex(where: { $0.id == group.id }) {
            groups[index] = group
        } else {
            groups.append(group)
        }
        save()
    }

    public func delete(groupID: UUID) {
        groups.removeAll { $0.id == groupID }
        for index in screens.indices where screens[index].groupID == groupID {
            screens[index].groupID = nil
        }
        save()
    }

    public func markConnected(screenID: UUID, at date: Date = Date()) {
        guard let index = screens.firstIndex(where: { $0.id == screenID }) else { return }
        screens[index].lastConnectedAt = date
        screens[index].connectionCount += 1
        save()
    }

    /// Remembers the addresses a saved host resolved to on a successful connection. Replaces
    /// the previous set (an address the Mac no longer uses shouldn't stay trusted); an empty
    /// result never wipes what is known.
    public func recordAddresses(_ addresses: [String], for screenID: UUID) {
        let normalized = AddressTrust.normalized(addresses)
        guard !normalized.isEmpty,
              let index = screens.firstIndex(where: { $0.id == screenID }),
              screens[index].knownAddresses != normalized else { return }
        screens[index].knownAddresses = normalized
        save()
    }

    public func screens(in groupID: UUID?, sortedBy order: LibrarySortOrder = .custom) -> [SavedScreen] {
        order.sorted(screens.filter { $0.groupID == groupID })
    }

    // MARK: - Persistence

    private nonisolated static func defaultFileURL() -> URL {
        let fileManager = FileManager.default
        let base: URL
        if let support = try? fileManager.url(for: .applicationSupportDirectory,
                                              in: .userDomainMask,
                                              appropriateFor: nil,
                                              create: true) {
            base = support
        } else {
            base = fileManager.temporaryDirectory
        }
        return base
            .appendingPathComponent("Poltergeist", isDirectory: true)
            .appendingPathComponent("library.json", isDirectory: false)
    }

    private func load() {
        let fileManager = FileManager.default
        guard fileManager.fileExists(atPath: fileURL.path) else { return }

        let data: Data
        do {
            data = try Data(contentsOf: fileURL)
        } catch {
            moveCorruptFileAside()
            return
        }

        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        do {
            let snapshot = try decoder.decode(Snapshot.self, from: data)
            screens = snapshot.screens
            groups = snapshot.groups
        } catch {
            screens = []
            groups = []
            moveCorruptFileAside()
        }
    }

    private func moveCorruptFileAside() {
        let fileManager = FileManager.default
        let backupURL = fileURL.appendingPathExtension("bak")
        try? fileManager.removeItem(at: backupURL)
        try? fileManager.moveItem(at: fileURL, to: backupURL)
    }

    private func save() {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let snapshot = Snapshot(screens: screens, groups: groups)
        do {
            let data = try encoder.encode(snapshot)
            let directory = fileURL.deletingLastPathComponent()
            try FileManager.default.createDirectory(at: directory,
                                                    withIntermediateDirectories: true,
                                                    attributes: nil)
            try data.write(to: fileURL, options: StorageProtection.writeOptions)
        } catch {
            // The in-memory state stays authoritative; report the failure without contents.
            onSaveFailure(error.localizedDescription)
        }
    }
}
