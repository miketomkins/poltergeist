import Foundation
import Security

public protocol CredentialStore: Sendable {
    func password(for screenID: UUID) throws -> String?
    func setPassword(_ password: String?, for screenID: UUID) throws
}

public enum KeychainError: Error, Equatable, Sendable {
    case unexpectedStatus(OSStatus)
    case invalidData
}

public final class KeychainCredentialStore: CredentialStore {
    private let service: String

    public init(service: String = "com.miketomkins.poltergeist") {
        self.service = service
    }

    private func baseQuery(for screenID: UUID) -> [String: Any] {
        return [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: screenID.uuidString
        ]
    }

    public func password(for screenID: UUID) throws -> String? {
        var query = baseQuery(for: screenID)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne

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

    public func setPassword(_ password: String?, for screenID: UUID) throws {
        let deleteStatus = SecItemDelete(baseQuery(for: screenID) as CFDictionary)
        if deleteStatus != errSecSuccess && deleteStatus != errSecItemNotFound {
            throw KeychainError.unexpectedStatus(deleteStatus)
        }
        guard let password = password else { return }

        var attributes = baseQuery(for: screenID)
        attributes[kSecValueData as String] = Data(password.utf8)
        attributes[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        let addStatus = SecItemAdd(attributes as CFDictionary, nil)
        guard addStatus == errSecSuccess else {
            throw KeychainError.unexpectedStatus(addStatus)
        }
    }
}

public final class InMemoryCredentialStore: CredentialStore, @unchecked Sendable {
    private let lock = NSLock()
    private var passwords: [UUID: String] = [:]

    public init() {}

    public func password(for screenID: UUID) throws -> String? {
        lock.lock()
        defer { lock.unlock() }
        return passwords[screenID]
    }

    public func setPassword(_ password: String?, for screenID: UUID) throws {
        lock.lock()
        defer { lock.unlock() }
        if let password = password {
            passwords[screenID] = password
        } else {
            passwords.removeValue(forKey: screenID)
        }
    }
}
