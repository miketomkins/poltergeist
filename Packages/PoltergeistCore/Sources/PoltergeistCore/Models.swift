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

    /// Whether the engine should redirect the clipboard: only when sync is on and the screen
    /// is opened for control (an observe-only session sends nothing).
    public var redirectsClipboard: Bool { clipboardSync && !observeOnly }

    public init(id: UUID = UUID(), name: String, host: String, port: Int = 5900, os: RemoteOS = .mac,
                username: String = "", groupID: UUID? = nil, controlMode: ControlMode = .touch,
                observeOnly: Bool = false, lastConnectedAt: Date? = nil, sortIndex: Int = 0,
                connectionCount: Int = 0, knownAddresses: [String] = [], clipboardSync: Bool = false) {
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
    }

    private enum CodingKeys: String, CodingKey {
        case id, name, host, port, os, username, groupID, controlMode, observeOnly
        case lastConnectedAt, sortIndex, connectionCount, knownAddresses, clipboardSync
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
        controlMode = try container.decode(ControlMode.self, forKey: .controlMode)
        observeOnly = try container.decode(Bool.self, forKey: .observeOnly)
        lastConnectedAt = try container.decodeIfPresent(Date.self, forKey: .lastConnectedAt)
        sortIndex = try container.decode(Int.self, forKey: .sortIndex)
        connectionCount = try container.decodeIfPresent(Int.self, forKey: .connectionCount) ?? 0
        knownAddresses = try container.decodeIfPresent([String].self, forKey: .knownAddresses) ?? []
        clipboardSync = try container.decodeIfPresent(Bool.self, forKey: .clipboardSync) ?? false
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
