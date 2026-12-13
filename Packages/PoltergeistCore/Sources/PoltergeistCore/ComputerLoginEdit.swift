import Foundation

public extension SavedScreen {
    /// Duplicate configuration only. A fresh ID leaves both original Keychain items untouched.
    func duplicateSettings(sortIndex: Int) -> SavedScreen {
        var copy = self
        copy.id = UUID()
        copy.name += " Copy"
        copy.lastConnectedAt = nil
        copy.connectionCount = 0
        copy.sortIndex = sortIndex
        copy.knownAddresses = []
        copy.sshHostKey = nil
        copy.allowsUnauthenticated = false
        copy.clipboardSync = false
        return copy
    }

    func hasSameHost(as other: SavedScreen) -> Bool {
        host.trimmingCharacters(in: .whitespacesAndNewlines)
            .caseInsensitiveCompare(other.host.trimmingCharacters(in: .whitespacesAndNewlines)) == .orderedSame
    }
}

/// A read-only plan until the editor commits. Cancelling never touches either Keychain item.
public struct ComputerLoginEdit {
    private let original: SavedScreen
    private let updated: SavedScreen

    public init(original: SavedScreen, updated: SavedScreen) {
        self.original = original
        self.updated = updated
    }

    public var changesIdentity: Bool {
        !updated.hasSameHost(as: original)
            || original.port != updated.port || original.sshPort != updated.sshPort
            || original.screenEnabled != updated.screenEnabled || original.sshEnabled != updated.sshEnabled
            || original.username != updated.username || original.sshUsername != updated.sshUsername
            || original.sshHostKey != updated.sshHostKey
    }

    /// Include dormant SSH items. A failed Keychain read must not count as a missing password.
    public func needsReview(in store: CredentialStore) throws -> Bool {
        guard changesIdentity else { return false }
        return try CredentialKind.allCases.contains { kind in
            try store.password(for: original.id, kind: kind) != nil
        }
    }

    public enum Choice {
        case keep, forget
    }

    /// Never revive a separate SSH item when switching to a shared login or back again.
    /// A replacement typed into the editor applies only to the primary account.
    public func apply(_ choice: Choice, replacement: String?, removePrimary: Bool,
                      in store: CredentialStore) throws {
        if changesIdentity && (choice == .forget || original.sshCredentialKind != .ssh
            || updated.sshCredentialKind != .ssh || !original.sshEnabled || !updated.sshEnabled) {
            try store.setPassword(nil, for: original.id, kind: .ssh)
        }
        if let replacement {
            try store.setPassword(replacement, for: original.id)
        } else if removePrimary || choice == .forget {
            try store.setPassword(nil, for: original.id)
        }
    }
}
