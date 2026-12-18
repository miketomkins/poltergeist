import Foundation

public enum RemoteOS: String, Codable, CaseIterable, Sendable {
    case mac
    case windows
    case linux
    case raspberryPi

    public var displayName: String {
        switch self {
        case .mac: return "Mac"
        case .windows: return "Windows"
        case .linux: return "Linux"
        case .raspberryPi: return "Raspberry Pi"
        }
    }
}

public enum ControlMode: String, Codable, CaseIterable, Sendable {
    case touch
    case trackpad
}

public struct SavedScreen: Identifiable, Codable, Hashable, Sendable {
    public var id: UUID
    public var name: String
    public var host: String
    public var port: Int
    public var os: RemoteOS
    public var username: String
    public var groupID: UUID?
    public var displayPreference = DisplayPreference()
    public var controlMode: ControlMode
    public var observeOnly: Bool
    public var lastConnectedAt: Date?
    public var sortIndex: Int
    /// How many sessions were started from the library. Added in 0.4; older library files
    /// have no value and decode as 0.
    public var connectionCount: Int
    /// Numeric addresses the host resolved to at the last successful connection, used to ask
    /// before the saved password goes to a changed address (see `AddressTrust`). Added in 0.7;
    /// older library files have no value and decode as empty.
    public var knownAddresses: [String]
    /// Two-way clipboard sync with the remote computer while a session is open. Off by
    /// default: nothing from the local clipboard is sent unless the user sends it explicitly.
    /// Added in 0.8; older library files have no value and decode as off.
    public var clipboardSync: Bool
    /// Legacy servers only. Never inherit this exception on a new destination.
    public var allowsUnauthenticated = false
    /// Whether the entry opens a screen session (VNC). Off for terminal-only computers such
    /// as a headless Linux box. Added in 0.9; older library files decode as on.
    public var screenEnabled: Bool
    /// Whether the entry offers a terminal (SSH). Added in 0.9; older files decode as off.
    public var sshEnabled: Bool
    /// SSH port, 22 unless set. Added in 0.9.
    public var sshPort: Int
    /// SSH user name when it differs from `username`; blank means "same as the screen".
    /// Only used while the screen is on: a terminal-only entry has one username. Added in 0.9.
    public var sshUsername: String
    /// The host key trusted at the first terminal connection, in OpenSSH public key form
    /// ("ssh-ed25519 AAAA…"). Nil until the user trusts one. Added in 0.9.
    public var sshHostKey: String?
    /// The SSH key Terminal signs in with, as its OpenSSH public key ("ssh-ed25519 AAAA…"),
    /// or nil to sign in with a password. Referring to the public key (not a record ID) lets a
    /// deleted and re-imported key work again. Screen sign-in never uses it. Added in 0.11;
    /// older library files decode as nil, so they keep signing in with a password.
    public var sshIdentityKey: String?

    /// Whether the engine should redirect the clipboard: only when sync is on and the screen
    /// is opened for control (an observe-only session sends nothing).
    public var redirectsClipboard: Bool { clipboardSync && !observeOnly && !allowsUnauthenticated }

    /// Tapping the entry opens the terminal instead of the screen (terminal-only computers).
    public var opensTerminalOnTap: Bool { !screenEnabled && sshEnabled }

    /// User name for the SSH login: `sshUsername` when the screen is on and it is set,
    /// otherwise the entry's username.
    public var effectiveSSHUsername: String {
        let override = sshUsername.trimmingCharacters(in: .whitespacesAndNewlines)
        if screenEnabled && !override.isEmpty { return override }
        return username.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Which Keychain item holds the SSH password: the entry's own password unless a separate
    /// SSH username is in use.
    public var sshCredentialKind: CredentialKind {
        effectiveSSHUsername == username.trimmingCharacters(in: .whitespacesAndNewlines) ? .screen : .ssh
    }

    /// Sets the host. A host the user typed in themselves is a new trust decision, not a moved
    /// computer, so a real change forgets the remembered addresses and the trusted SSH key.
    public mutating func setHost(_ newHost: String) {
        let trimmed = newHost.trimmingCharacters(in: .whitespacesAndNewlines)
        let current = host.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.caseInsensitiveCompare(current) != .orderedSame {
            displayPreference = DisplayPreference()
            knownAddresses = []
            allowsUnauthenticated = false
            sshHostKey = nil
        }
        host = trimmed
    }

    public init(id: UUID = UUID(), name: String, host: String, port: Int = 5900, os: RemoteOS = .mac,
                username: String = "", groupID: UUID? = nil, controlMode: ControlMode = .touch,
                observeOnly: Bool = false, lastConnectedAt: Date? = nil, sortIndex: Int = 0,
                connectionCount: Int = 0, knownAddresses: [String] = [], clipboardSync: Bool = false,
                screenEnabled: Bool = true, sshEnabled: Bool = false, sshPort: Int = 22,
                sshUsername: String = "", sshHostKey: String? = nil, sshIdentityKey: String? = nil) {
        self.id = id
        self.name = name
        self.host = host
        self.port = port
        self.os = os
        self.username = username
        self.groupID = groupID
        self.controlMode = controlMode
        self.observeOnly = observeOnly
        self.lastConnectedAt = lastConnectedAt
        self.sortIndex = sortIndex
        self.connectionCount = connectionCount
        self.knownAddresses = knownAddresses
        self.clipboardSync = clipboardSync
        self.screenEnabled = screenEnabled
        self.sshEnabled = sshEnabled
        self.sshPort = sshPort
        self.sshUsername = sshUsername
        self.sshHostKey = sshHostKey
        self.sshIdentityKey = sshIdentityKey
    }

    private enum CodingKeys: String, CodingKey {
        case id, name, host, port, os, username, groupID, controlMode, observeOnly, displayPreference
        case lastConnectedAt, sortIndex, connectionCount, knownAddresses, clipboardSync, allowsUnauthenticated
        case screenEnabled, sshEnabled, sshPort, sshUsername, sshHostKey, sshIdentityKey
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        name = try container.decode(String.self, forKey: .name)
        host = try container.decode(String.self, forKey: .host)
        port = try container.decode(Int.self, forKey: .port)
        os = try container.decode(RemoteOS.self, forKey: .os)
        username = try container.decode(String.self, forKey: .username)
        groupID = try container.decodeIfPresent(UUID.self, forKey: .groupID)
        displayPreference = (try? container.decode(DisplayPreference.self, forKey: .displayPreference)) ?? DisplayPreference()
        controlMode = try container.decode(ControlMode.self, forKey: .controlMode)
        observeOnly = try container.decode(Bool.self, forKey: .observeOnly)
        lastConnectedAt = try container.decodeIfPresent(Date.self, forKey: .lastConnectedAt)
        sortIndex = try container.decode(Int.self, forKey: .sortIndex)
        connectionCount = try container.decodeIfPresent(Int.self, forKey: .connectionCount) ?? 0
        knownAddresses = try container.decodeIfPresent([String].self, forKey: .knownAddresses) ?? []
        allowsUnauthenticated = try container.decodeIfPresent(Bool.self, forKey: .allowsUnauthenticated) ?? false
        clipboardSync = try container.decodeIfPresent(Bool.self, forKey: .clipboardSync) ?? false
        screenEnabled = try container.decodeIfPresent(Bool.self, forKey: .screenEnabled) ?? true
        sshEnabled = try container.decodeIfPresent(Bool.self, forKey: .sshEnabled) ?? false
        sshPort = try container.decodeIfPresent(Int.self, forKey: .sshPort) ?? 22
        sshUsername = try container.decodeIfPresent(String.self, forKey: .sshUsername) ?? ""
        sshHostKey = try container.decodeIfPresent(String.self, forKey: .sshHostKey)
        sshIdentityKey = try container.decodeIfPresent(String.self, forKey: .sshIdentityKey)
    }
}

public struct ScreenGroup: Identifiable, Codable, Hashable, Sendable {
    public var id: UUID
    public var name: String
    public var sortIndex: Int

    public init(id: UUID = UUID(), name: String, sortIndex: Int = 0) {
        self.id = id
        self.name = name
        self.sortIndex = sortIndex
    }
}
