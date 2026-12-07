import Foundation

/// Validation for the editor's Access and Connection groups: which ports are shown, and why
/// the confirm button is disabled.
public struct ComputerAccessForm: Equatable, Sendable {
    public var name: String
    public var host: String
    public var screenEnabled: Bool
    public var sshEnabled: Bool
    public var screenPortText: String
    public var sshPortText: String

    public init(name: String, host: String, screenEnabled: Bool, sshEnabled: Bool,
                screenPortText: String, sshPortText: String) {
        self.name = name
        self.host = host
        self.screenEnabled = screenEnabled
        self.sshEnabled = sshEnabled
        self.screenPortText = screenPortText
        self.sshPortText = sshPortText
    }

    public static func port(from text: String) -> Int? {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        guard let value = Int(trimmed), (1...65535).contains(value) else { return nil }
        return value
    }

    /// At least one way in must be on.
    public var hasAccess: Bool { screenEnabled || sshEnabled }

    /// Parsed screen port, or nil when invalid. Ignored while the screen is off.
    public var screenPort: Int? { Self.port(from: screenPortText) }
    /// Parsed SSH port, or nil when invalid. Ignored while the terminal is off.
    public var sshPort: Int? { Self.port(from: sshPortText) }

    public var screenPortInvalid: Bool { screenEnabled && screenPort == nil }
    public var sshPortInvalid: Bool { sshEnabled && sshPort == nil }

    public var canSave: Bool {
        !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && !host.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && hasAccess && !screenPortInvalid && !sshPortInvalid
    }
}

/// Copy that depends on the remote operating system.
public extension RemoteOS {
    /// Placeholder for the Username field.
    var usernamePrompt: String {
        self == .mac ? "Mac Short Name" : "Username"
    }

    /// What the computer needs for a terminal connection.
    var sshRequirement: String {
        switch self {
        case .mac: return "Terminal uses Remote Login (System Settings › General › Sharing)."
        case .windows: return "Terminal needs OpenSSH Server turned on in Windows."
        case .linux, .raspberryPi: return "Terminal needs an SSH server (sshd) on the computer."
        }
    }

    /// Noun used in prompts: "Mac" or "computer".
    var computerNoun: String {
        self == .mac ? "Mac" : "computer"
    }
}
