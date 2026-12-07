import Foundation
import Security

/// Which of an entry's saved passwords: the screen's (also used for SSH with the same
/// username) or a separate SSH login.
public enum CredentialKind: String, CaseIterable, Sendable {
    case screen
    case ssh

    /// Keychain account for this kind. The screen password keeps the bare UUID that builds
    /// before 0.9 used, so existing items are found unchanged.
    func account(for screenID: UUID) -> String {
        switch self {
        case .screen: return screenID.uuidString
        case .ssh: return screenID.uuidString + ".ssh"
        }
    }
}

public protocol CredentialStore: Sendable {
    func password(for screenID: UUID, kind: CredentialKind) throws -> String?
    func setPassword(_ password: String?, for screenID: UUID, kind: CredentialKind) throws
}

public extension CredentialStore {
    func password(for screenID: UUID) throws -> String? {
        try password(for: screenID, kind: .screen)
    }

    func setPassword(_ password: String?, for screenID: UUID) throws {
        try setPassword(password, for: screenID, kind: .screen)
    }

    /// Removes every saved password of an entry (used when it is deleted).
    func removeAllPasswords(for screenID: UUID) throws {
        for kind in CredentialKind.allCases {
            try setPassword(nil, for: screenID, kind: kind)
        }
    }

    /// Copies every saved password of one entry to another (used by Duplicate).
    func copyPasswords(from source: UUID, to destination: UUID) {
        for kind in CredentialKind.allCases {
            if let stored = try? password(for: source, kind: kind) {
                _ = try? setPassword(stored, for: destination, kind: kind)
            }
        }
    }
}

public enum KeychainError: Error, Equatable, Sendable {
    case unexpectedStatus(OSStatus)
    case invalidData
}

public final class KeychainCredentialStore: CredentialStore {
    private let service: String

    /// Saved passwords stay on this device: they are not restored to another device from a
    /// backup and are not readable before the first unlock after a restart.
    static let accessibility = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly

    public init(service: String = "com.miketomkins.poltergeist") {
        self.service = service
    }

    private func baseQuery(for screenID: UUID, kind: CredentialKind = .screen) -> [String: Any] {
        return [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: kind.account(for: screenID)
        ]
    }

    /// Lookup query. It deliberately has no accessibility filter so items written by older
    /// builds are still found before they are migrated.
    func readQuery(for screenID: UUID, kind: CredentialKind = .screen) -> [String: Any] {
        var query = baseQuery(for: screenID, kind: kind)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        return query
    }

    func addAttributes(password: String, for screenID: UUID, kind: CredentialKind = .screen) -> [String: Any] {
        var attributes = baseQuery(for: screenID, kind: kind)
        attributes[kSecValueData as String] = Data(password.utf8)
        attributes[kSecAttrAccessible as String] = Self.accessibility
        return attributes
    }

    /// Every generic-password item of this service, whatever class it was saved with.
    func migrationQuery() -> [String: Any] {
        return [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service
        ]
    }

    func migrationAttributes() -> [String: Any] {
        return [kSecAttrAccessible as String: Self.accessibility]
    }

    /// Moves passwords saved by older builds to the this-device-only class. Safe to run on
    /// every launch; the password data itself is unchanged.
    @discardableResult
    public func migrateAccessibility() -> OSStatus {
        let status = SecItemUpdate(migrationQuery() as CFDictionary,
                                   migrationAttributes() as CFDictionary)
        if status != errSecSuccess && status != errSecItemNotFound {
            StorageProtection.logger.error("Keychain accessibility migration failed with status \(status, privacy: .public)")
        }
        return status
    }

    public func password(for screenID: UUID, kind: CredentialKind) throws -> String? {
        let query = readQuery(for: screenID, kind: kind)

        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound {
            return nil
        }
        guard status == errSecSuccess else {
            throw KeychainError.unexpectedStatus(status)
        }
        guard let data = result as? Data, let string = String(data: data, encoding: .utf8) else {
            throw KeychainError.invalidData
        }
        return string
    }

    public func setPassword(_ password: String?, for screenID: UUID, kind: CredentialKind) throws {
        let deleteStatus = SecItemDelete(baseQuery(for: screenID, kind: kind) as CFDictionary)
        if deleteStatus != errSecSuccess && deleteStatus != errSecItemNotFound {
            throw KeychainError.unexpectedStatus(deleteStatus)
        }
        guard let password = password else { return }

        let attributes = addAttributes(password: password, for: screenID, kind: kind)
        let addStatus = SecItemAdd(attributes as CFDictionary, nil)
        guard addStatus == errSecSuccess else {
            throw KeychainError.unexpectedStatus(addStatus)
        }
    }
}

public final class InMemoryCredentialStore: CredentialStore, @unchecked Sendable {
    private let lock = NSLock()
    private var passwords: [String: String] = [:]

    public init() {}

    public func password(for screenID: UUID, kind: CredentialKind) throws -> String? {
        lock.lock()
        defer { lock.unlock() }
        return passwords[kind.account(for: screenID)]
    }

    public func setPassword(_ password: String?, for screenID: UUID, kind: CredentialKind) throws {
        lock.lock()
        defer { lock.unlock() }
        let account = kind.account(for: screenID)
        if let password = password {
            passwords[account] = password
        } else {
            passwords.removeValue(forKey: account)
        }
    }
}
