import Foundation
import Security

/// A saved SSH identity. Only public, non-secret data lives here (and in library.json); the
/// private key is a separate Keychain item named by `id`.
///
/// Computers refer to a key by `publicKey`, not `id`, so deleting a key and importing the
/// same file again restores every computer that used it.
public struct SSHKeyRecord: Codable, Identifiable, Equatable, Sendable {
    public enum Origin: String, Codable, Sendable {
        case imported
        case generated
    }

    public var id: UUID
    public var name: String
    /// OpenSSH public key line without a comment: "ssh-ed25519 AAAA…".
    public var publicKey: String
    public var origin: Origin
    public var createdAt: Date

    public init(id: UUID = UUID(), name: String, publicKey: String, origin: Origin,
                createdAt: Date = Date()) {
        self.id = id
        self.name = name
        // Keep "type base64" only: a file's comment is not part of the key.
        self.publicKey = publicKey.split(whereSeparator: \.isWhitespace).prefix(2).joined(separator: " ")
        self.origin = origin
        // library.json stores ISO 8601 dates in whole seconds; match that so a record
        // equals itself after a save and reload.
        self.createdAt = Date(timeIntervalSince1970: createdAt.timeIntervalSince1970.rounded(.down))
    }

    public var parsedPublicKey: OpenSSHPublicKey? { OpenSSHPublicKey(publicKey) }

    /// "SHA256:…", or the raw line if it can't be parsed.
    public var fingerprint: String { parsedPublicKey?.sha256Fingerprint ?? publicKey }

    /// "ED25519", "ECDSA P-256" and so on.
    public var displayType: String { parsedPublicKey?.displayType ?? "SSH" }
}

/// Where private key bytes are kept. The Keychain in the app; in memory in tests.
public protocol SSHKeyMaterialStore: Sendable {
    func material(for keyID: UUID) throws -> Data?
    /// Stores `material`, or deletes the item when nil.
    func setMaterial(_ material: Data?, for keyID: UUID) throws
    /// IDs of every stored item, so items with no library record can be removed.
    func storedKeyIDs() throws -> [UUID]
}

public enum SSHKeyImportError: Error, Equatable, Sendable {
    /// The same public key is already saved under this name.
    case duplicate(existingName: String)
    case emptyName
    /// The private key could not be written to the Keychain. Nothing was saved.
    case keychainFailed
    /// The library could not be written. The Keychain item was removed again.
    case librarySaveFailed
}

public enum SSHKeyDeleteError: Error, Equatable, Sendable {
    /// The library could not be written; the key is still saved and usable.
    case librarySaveFailed
}

/// How a computer's terminal signs in, resolved against the saved keys.
public enum SSHIdentityState: Equatable, Sendable {
    case password
    case key(SSHKeyRecord)
    /// The chosen key is no longer saved. Terminal refuses to connect instead of
    /// falling back to a password; `publicKey` is what the computer still refers to.
    case missing(publicKey: String)

    /// Fingerprint of a missing key, for messages.
    public var missingFingerprint: String? {
        guard case .missing(let key) = self else { return nil }
        return OpenSSHPublicKey(key)?.sha256Fingerprint ?? key
    }
}

@MainActor
public extension LibraryStore {
    func sshIdentityState(for screen: SavedScreen) -> SSHIdentityState {
        guard let key = screen.sshIdentityKey else { return .password }
        if let record = sshKey(withPublicKey: key) { return .key(record) }
        return .missing(publicKey: key)
    }

    /// Saved computers whose terminal signs in with this key, by name.
    func computers(using record: SSHKeyRecord) -> [SavedScreen] {
        guard let wanted = record.parsedPublicKey else { return [] }
        return screens
            .filter { $0.sshIdentityKey.flatMap(OpenSSHPublicKey.init) == wanted }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    func sshKey(withPublicKey publicKey: String) -> SSHKeyRecord? {
        guard let wanted = OpenSSHPublicKey(publicKey) else { return nil }
        return sshKeys.first { $0.parsedPublicKey == wanted }
    }

    /// Saves a new key: private bytes to the Keychain first, then the record to the library.
    /// If the library write fails the Keychain item is removed again, so a failed import
    /// never leaves private material behind or touches an existing key.
    @discardableResult
    func importSSHKey(name: String, publicKey: String, material: Data, origin: SSHKeyRecord.Origin,
                      into keys: SSHKeyMaterialStore) throws -> SSHKeyRecord {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw SSHKeyImportError.emptyName }
        if let existing = sshKey(withPublicKey: publicKey) {
            throw SSHKeyImportError.duplicate(existingName: existing.name)
        }
        let record = SSHKeyRecord(name: trimmed, publicKey: publicKey, origin: origin)
        do {
            try keys.setMaterial(material, for: record.id)
        } catch {
            throw SSHKeyImportError.keychainFailed
        }
        guard upsert(record) else {
            try? keys.setMaterial(nil, for: record.id)
            dismissSaveFailure() // The import sheet reports it.
            throw SSHKeyImportError.librarySaveFailed
        }
        return record
    }

    /// Removes the record first, then the private bytes. A library failure keeps the key
    /// whole; a Keychain failure after it leaves an orphan that `removeOrphanedSSHKeys`
    /// clears on a later launch. Computers keep their reference (the public key), so they
    /// report the key as missing instead of silently switching to a password.
    func deleteSSHKey(id: UUID, from keys: SSHKeyMaterialStore) throws {
        guard deleteRecord(sshKeyID: id) else {
            dismissSaveFailure()
            throw SSHKeyDeleteError.librarySaveFailed
        }
        try? keys.setMaterial(nil, for: id)
    }

    @discardableResult
    func renameSSHKey(id: UUID, to name: String) -> Bool {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, var record = sshKeys.first(where: { $0.id == id }) else { return false }
        guard record.name != trimmed else { return true }
        record.name = trimmed
        return upsert(record)
    }

    /// Deletes Keychain items that no library record names, for example after a delete
    /// whose Keychain step failed. Skipped while the library can't be read, so an
    /// unreadable library never costs the user their keys.
    func removeOrphanedSSHKeys(in keys: SSHKeyMaterialStore) {
        guard loadFailure == nil, let stored = try? keys.storedKeyIDs() else { return }
        let known = Set(sshKeys.map(\.id))
        for id in stored where !known.contains(id) {
            try? keys.setMaterial(nil, for: id)
        }
    }
}

// MARK: - Keychain

public final class KeychainSSHKeyStore: SSHKeyMaterialStore {
    private let writer: any KeychainWriting
    private let service: String

    /// A separate service from saved passwords, so password migrations never touch keys.
    public convenience init(service: String = "com.miketomkins.poltergeist.ssh-key") {
        self.init(service: service, writer: SecurityWriter())
    }

    init(service: String, writer: any KeychainWriting) {
        self.service = service
        self.writer = writer
    }

    private func query(for keyID: UUID) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: keyID.uuidString
        ]
    }

    public func material(for keyID: UUID) throws -> Data? {
        var query = query(for: keyID)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess else { throw KeychainError.unexpectedStatus(status) }
        guard let data = result as? Data else { throw KeychainError.invalidData }
        return data
    }

    public func setMaterial(_ material: Data?, for keyID: UUID) throws {
        let query = query(for: keyID)
        guard let material else {
            let status = writer.delete(query)
            guard status == errSecSuccess || status == errSecItemNotFound else {
                throw KeychainError.unexpectedStatus(status)
            }
            return
        }
        var attributes = query
        attributes[kSecValueData as String] = material
        // Same class as saved passwords: this device only, never synced or restored elsewhere.
        attributes[kSecAttrAccessible as String] = KeychainCredentialStore.accessibility
        let status = writer.add(attributes)
        guard status == errSecSuccess else { throw KeychainError.unexpectedStatus(status) }
    }

    public func storedKeyIDs() throws -> [UUID] {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecReturnAttributes as String: true,
            kSecMatchLimit as String: kSecMatchLimitAll
        ]
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound { return [] }
        guard status == errSecSuccess, let items = result as? [[String: Any]] else {
            throw KeychainError.unexpectedStatus(status)
        }
        return items.compactMap { ($0[kSecAttrAccount as String] as? String).flatMap(UUID.init) }
    }
}

public final class InMemorySSHKeyStore: SSHKeyMaterialStore, @unchecked Sendable {
    private let lock = NSLock()
    private var items: [UUID: Data] = [:]

    public init() {}

    public func material(for keyID: UUID) throws -> Data? {
        lock.withLock { items[keyID] }
    }

    public func setMaterial(_ material: Data?, for keyID: UUID) throws {
        lock.withLock { items[keyID] = material }
    }

    public func storedKeyIDs() throws -> [UUID] {
        lock.withLock { Array(items.keys) }
    }
}
