import Foundation
import Observation

@MainActor
@Observable
public final class LibraryStore {
    public enum LoadFailure: Equatable {
        case unavailable
        case malformed
    }

    public private(set) var screens: [SavedScreen] = []
    public private(set) var groups: [ScreenGroup] = []
    public private(set) var loadFailure: LoadFailure?
    public private(set) var saveFailed = false

    // A saved computer can change destinations without changing its ID. Retire
    // cached pixels and any pending cache reads when the edit becomes durable.
    private var previewKeys: [UUID: UUID] = [:]
    private let fileURL: URL
    public let thumbnails: ThumbnailStore
    private let onSaveFailure: (String) -> Void

    private struct Snapshot: Codable {
        var screens: [SavedScreen]
        var groups: [ScreenGroup]
    }

    public init(fileURL: URL? = nil, thumbnails: ThumbnailStore? = nil,
                onSaveFailure: ((String) -> Void)? = nil) {
        // A temporary fallback would show a second, empty library during an outage.
        self.fileURL = fileURL ?? URL.applicationSupportDirectory
            .appendingPathComponent("Poltergeist", isDirectory: true)
            .appendingPathComponent("library.json", isDirectory: false)
        self.thumbnails = thumbnails
            ?? ThumbnailStore(directory: self.fileURL.deletingLastPathComponent()
                .appendingPathComponent("Thumbnails", isDirectory: true))
        self.onSaveFailure = onSaveFailure ?? { message in
            StorageProtection.logger.error("Library save failed: \(message, privacy: .public)")
        }
        load()
    }

    public func retryLoad() {
        guard loadFailure != nil else { return }
        load()
    }

    public func dismissSaveFailure() {
        saveFailed = false
    }

    public func previewCacheKey(for screenID: UUID) -> UUID {
        previewKeys[screenID] ?? screenID
    }

    @discardableResult
    public func upsert(_ screen: SavedScreen) -> Bool {
        var changedDestination = false
        let saved = commit { snapshot in
            if let index = snapshot.screens.firstIndex(where: { $0.id == screen.id }) {
                let previous = snapshot.screens[index]
                changedDestination = !screen.hasSameHost(as: previous) || screen.port != previous.port
                    || screen.username != previous.username || screen.screenEnabled != previous.screenEnabled
                snapshot.screens[index] = screen
            } else {
                snapshot.screens.append(screen)
            }
        }
        if saved && changedDestination {
            thumbnails.delete(for: screen.id)
            previewKeys[screen.id] = UUID()
        }
        return saved
    }

    @discardableResult
    public func delete(screenID: UUID) -> Bool {
        guard commit({ $0.screens.removeAll { $0.id == screenID } }) else { return false }
        thumbnails.delete(for: screenID)
        previewKeys[screenID] = nil
        return true
    }

    public func upsert(_ group: ScreenGroup) {
        commit { snapshot in
            if let index = snapshot.groups.firstIndex(where: { $0.id == group.id }) {
                snapshot.groups[index] = group
            } else {
                snapshot.groups.append(group)
            }
        }
    }

    public func delete(groupID: UUID) {
        commit { snapshot in
            snapshot.groups.removeAll { $0.id == groupID }
            for index in snapshot.screens.indices where snapshot.screens[index].groupID == groupID {
                snapshot.screens[index].groupID = nil
            }
        }
    }

    public func markConnected(screenID: UUID, at date: Date = Date()) {
        guard let index = screens.firstIndex(where: { $0.id == screenID }) else { return }
        commit { snapshot in
            snapshot.screens[index].lastConnectedAt = date
            snapshot.screens[index].connectionCount += 1
        }
    }

    /// Remembers the addresses a saved host resolved to on a successful connection. Replaces
    /// the previous set (an address the Mac no longer uses shouldn't stay trusted); an empty
    /// result never wipes what is known.
    public func recordAddresses(_ addresses: [String], for screenID: UUID) {
        let normalized = AddressTrust.normalized(addresses)
        guard !normalized.isEmpty,
              let index = screens.firstIndex(where: { $0.id == screenID }),
              screens[index].knownAddresses != normalized else { return }
        commit { $0.screens[index].knownAddresses = normalized }
    }

    public func screens(in groupID: UUID?, sortedBy order: LibrarySortOrder = .custom) -> [SavedScreen] {
        order.sorted(screens.filter { $0.groupID == groupID })
    }

    // MARK: - Persistence

    private func load() {
        // fileExists also returns false on some access errors. Only a confirmed missing
        // file on the initial read is a new library. Never reset after a failed read.
        let data: Data
        do {
            data = try Data(contentsOf: fileURL)
        } catch CocoaError.fileReadNoSuchFile where loadFailure == nil {
            return
        } catch {
            loadFailure = .unavailable
            return
        }

        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        do {
            let snapshot = try decoder.decode(Snapshot.self, from: data)
            // Duplicate IDs would alias previews or cause one deletion to remove multiple records.
            guard Set(snapshot.screens.map(\.id)).count == snapshot.screens.count,
                  Set(snapshot.groups.map(\.id)).count == snapshot.groups.count else {
                loadFailure = .malformed
                return
            }
            screens = snapshot.screens
            groups = snapshot.groups
            loadFailure = nil
        } catch {
            // Leave the original and any backup from earlier versions untouched.
            loadFailure = .malformed
            return
        }
        StorageProtection.protectExisting(fileURL)
        thumbnails.removeOrphans(keeping: Set(screens.map(\.id)))
        thumbnails.protectExistingFiles()
    }

    /// Publish only durable changes. Failed writes must not leave a new trusted host in
    /// memory, or silently commit an earlier failed edit on the next unrelated save.
    @discardableResult
    private func commit(_ change: (inout Snapshot) -> Void) -> Bool {
        guard loadFailure == nil else { return false }
        var snapshot = Snapshot(screens: screens, groups: groups)
        change(&snapshot)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        do {
            let data = try encoder.encode(snapshot)
            let directory = fileURL.deletingLastPathComponent()
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try data.write(to: fileURL, options: StorageProtection.writeOptions)
            screens = snapshot.screens
            groups = snapshot.groups
            saveFailed = false
            return true
        } catch {
            saveFailed = true
            onSaveFailure("Could not write the library.")
            return false
        }
    }
}
