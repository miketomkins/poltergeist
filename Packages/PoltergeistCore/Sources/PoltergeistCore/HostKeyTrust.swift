import Foundation
import CryptoKit

/// What to do with the host key an SSH server presented, given the key trusted for the entry.
public enum HostKeyDecision: Equatable, Sendable {
    /// No key trusted yet: show the fingerprint and ask before any password is sent.
    case askToTrust
    /// The presented key is the trusted one.
    case trusted
    /// A different key than the trusted one: block the connection.
    case changed
}

/// Trust-on-first-use host key pinning for terminal connections.
///
/// Unlike RFB, SSH proves the server's identity: the server signs the key exchange with its
/// host key, so a pinned key catches a different machine at the same address. That makes the
/// address tripwire in `AddressTrust` unnecessary for terminal connections.
public enum HostKeyTrust {
    public static func decision(presented: String, trusted: String?) -> HostKeyDecision {
        guard let trusted, let pinned = OpenSSHPublicKey(trusted) else { return .askToTrust }
        guard let current = OpenSSHPublicKey(presented) else { return .changed }
        return pinned == current ? .trusted : .changed
    }
}

/// A public key in OpenSSH form: "<type> <base64 blob> [comment]".
public struct OpenSSHPublicKey: Equatable, Sendable {
    /// Algorithm name, such as "ssh-ed25519" or "ecdsa-sha2-nistp256".
    public let type: String
    /// The key in SSH wire format (the base64-decoded blob).
    public let blob: Data

    public init?(_ text: String) {
        let parts = text.split(whereSeparator: { $0 == " " || $0 == "\t" || $0 == "\n" })
        guard parts.count >= 2, let blob = Data(base64Encoded: String(parts[1])), !blob.isEmpty else {
            return nil
        }
        // The blob starts with the algorithm name as an SSH string; it must agree with the prefix.
        guard let embedded = Self.leadingString(in: blob), embedded == String(parts[0]) else {
            return nil
        }
        self.type = String(parts[0])
        self.blob = blob
    }

    /// OpenSSH-style fingerprint: "SHA256:" plus unpadded base64 of the blob's SHA-256.
    public var sha256Fingerprint: String {
        let digest = SHA256.hash(data: blob)
        var encoded = Data(digest).base64EncodedString()
        while encoded.hasSuffix("=") { encoded.removeLast() }
        return "SHA256:" + encoded
    }

    /// Short algorithm label for people: "ED25519", "ECDSA P-256", "RSA".
    public var displayType: String {
        switch type {
        case "ssh-ed25519": return "ED25519"
        case "ecdsa-sha2-nistp256": return "ECDSA P-256"
        case "ecdsa-sha2-nistp384": return "ECDSA P-384"
        case "ecdsa-sha2-nistp521": return "ECDSA P-521"
        case "ssh-rsa": return "RSA"
        default: return type
        }
    }

    private static func leadingString(in blob: Data) -> String? {
        let bytes = [UInt8](blob)
        guard bytes.count >= 4 else { return nil }
        let length = Int(bytes[0]) << 24 | Int(bytes[1]) << 16 | Int(bytes[2]) << 8 | Int(bytes[3])
        guard length > 0, length <= 64, bytes.count >= 4 + length else { return nil }
        return String(bytes: bytes[4..<(4 + length)], encoding: .utf8)
    }
}
