import Foundation

public extension SavedScreen {
    /// Duplicate configuration only. A fresh ID leaves both original Keychain items untouched.
    func duplicateSettings(sortIndex: Int) -> SavedScreen {
        var copy = self
        copy.id = UUID()
        copy.displayPreference = DisplayPreference()
        copy.name += " Copy"
        copy.lastConnectedAt = nil
        copy.connectionCount = 0
        copy.sortIndex = sortIndex
        copy.knownAddresses = []
        copy.sshHostKey = nil
        // A duplicate starts without sign-in details; the user picks the key again.
        copy.sshIdentityKey = nil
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
                      removeSeparateSSH: Bool = false,
                      in store: CredentialStore, commit: () -> Bool = { true }) throws {
        var changes: [(CredentialKind, String?)] = []
        let retireSeparateLogin = changesIdentity && (original.sshCredentialKind != .ssh
            || updated.sshCredentialKind != .ssh || !original.sshEnabled || !updated.sshEnabled)
        if removeSeparateSSH || choice == .forget || retireSeparateLogin {
            changes.append((.ssh, nil))
        }
        if let replacement {
            changes.append((.screen, replacement))
        } else if removePrimary || choice == .forget {
            changes.append((.screen, nil))
        }
        try store.applyChanges(changes, for: original.id, commit: commit)
    }
}

public extension SavedScreen {
    /// A Screen sign-in cannot silently change the shared Terminal account.
    /// A different username can still connect once, then be saved in the editor.
    func matchesScreenLogin(_ login: String, requiresUsername: Bool) -> Bool {
        guard requiresUsername else { return true }
        let trimmed = login.trimmingCharacters(in: .whitespacesAndNewlines)
        return !trimmed.isEmpty && trimmed == username
    }

    /// A username supplied at Terminal sign-in must stay paired with its password.
    /// Retire a separate password on return to a shared account.
    func rememberTerminalLogin(username login: String, password: String,
                               in store: CredentialStore, commit: (SavedScreen) -> Bool) throws {
        var updated = self
        if login != effectiveSSHUsername {
            if screenEnabled { updated.sshUsername = login }
            else { updated.username = login }
        }
        var changes: [(CredentialKind, String?)] = []
        if sshCredentialKind == .ssh && updated.sshCredentialKind == .screen {
            changes.append((.ssh, nil))
        }
        changes.append((updated.sshCredentialKind, password))
        try store.applyChanges(changes, for: id) { updated == self || commit(updated) }
    }
}
