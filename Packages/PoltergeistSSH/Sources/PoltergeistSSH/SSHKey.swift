import Foundation
import CryptoKit
import NIOCore
import NIOSSH
import Citadel

/// How a terminal signs in. Exactly one method is offered per connection: a rejected key
/// never falls back to a password, and a password login never offers a key.
public enum SSHLogin: Sendable {
    case password(String)
    case key(SSHPrivateKey)
}

/// Why an OpenSSH private key file could not be read. None of the cases carry key material.
public enum SSHKeyError: Error, Equatable, Sendable {
    /// Not an OpenSSH private key ("-----BEGIN OPENSSH PRIVATE KEY-----"), or damaged.
    case invalidFormat
    /// A valid key of a type this build can't sign in with, such as "ssh-rsa".
    case unsupportedType(String)
    /// The file is protected and no passphrase was given.
    case passphraseRequired
    /// The passphrase did not decrypt the file.
    case wrongPassphrase
}

/// An Ed25519 identity for SSH sign-in.
///
/// Holds the private key in memory only. Callers that store it keep `rawRepresentation`
/// (the 32-byte seed) in the Keychain and the `publicKey` line anywhere else; the
/// passphrase of an imported file is used once to decrypt it and then discarded.
public struct SSHPrivateKey: Sendable {
    let key: Curve25519.Signing.PrivateKey

    /// Public key in OpenSSH form: "ssh-ed25519 AAAA…" (no comment).
    public let publicKey: String

    /// Rebuilds a key from the 32 bytes of `rawRepresentation`.
    public init(rawEd25519 data: Data) throws {
        guard data.count == 32, let key = try? Curve25519.Signing.PrivateKey(rawRepresentation: data) else {
            throw SSHKeyError.invalidFormat
        }
        self.init(key: key)
    }

    /// Generates a new key on this device.
    public static func generateEd25519() -> SSHPrivateKey {
        SSHPrivateKey(key: Curve25519.Signing.PrivateKey())
    }

    /// Reads an OpenSSH private key file (the format `ssh-keygen` writes by default).
    /// Supports unencrypted and passphrase-protected Ed25519 keys (bcrypt, aes128-ctr or
    /// aes256-ctr, as Citadel 0.12.1 implements).
    public init(openSSH text: String, passphrase: String? = nil) throws {
        let header = try OpenSSHKeyHeader(text)
        guard header.keyType == "ssh-ed25519" else {
            throw SSHKeyError.unsupportedType(header.keyType)
        }
        let passphraseData = passphrase.flatMap { $0.isEmpty ? nil : Data($0.utf8) }
        if header.isEncrypted && passphraseData == nil {
            throw SSHKeyError.passphraseRequired
        }
        do {
            // Citadel only strips "\n", so hand it the file without CRs or outer whitespace.
            let normalized = text.replacingOccurrences(of: "\r", with: "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let key = try Curve25519.Signing.PrivateKey(sshEd25519: normalized, decryptionKey: passphraseData)
            self.init(key: key)
        } catch {
            // With a passphrase, a failed check after decryption means the wrong one was
            // given. Citadel's parse errors aren't public, so they are not matched by type.
            throw header.isEncrypted ? SSHKeyError.wrongPassphrase : SSHKeyError.invalidFormat
        }
    }

    /// What an OpenSSH private key file is, read without decrypting it: its algorithm
    /// ("ssh-ed25519") and whether it needs a passphrase. Throws `SSHKeyError.invalidFormat`.
    public static func inspect(openSSH text: String) throws -> (keyType: String, isEncrypted: Bool) {
        let header = try OpenSSHKeyHeader(text)
        return (header.keyType, header.isEncrypted)
    }

    init(key: Curve25519.Signing.PrivateKey) {
        self.key = key
        self.publicKey = String(openSSHPublicKey: NIOSSHPrivateKey(ed25519Key: key).publicKey)
    }

    /// The 32-byte private seed, for storage in the Keychain only.
    public var rawRepresentation: Data { key.rawRepresentation }

    var nioKey: NIOSSHPrivateKey { NIOSSHPrivateKey(ed25519Key: key) }
}

/// The unencrypted part of an "openssh-key-v1" file: cipher name and public key type.
/// Read separately so callers get a precise error before any decryption is attempted.
struct OpenSSHKeyHeader: Equatable {
    var cipher: String
    var keyType: String

    var isEncrypted: Bool { cipher != "none" }

    private static let begin = "-----BEGIN OPENSSH PRIVATE KEY-----"
    private static let end = "-----END OPENSSH PRIVATE KEY-----"

    init(_ text: String) throws {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix(Self.begin), trimmed.hasSuffix(Self.end) else {
            throw SSHKeyError.invalidFormat
        }
        let body = trimmed.dropFirst(Self.begin.count).dropLast(Self.end.count)
            .filter { !$0.isWhitespace }
        guard let data = Data(base64Encoded: String(body)) else { throw SSHKeyError.invalidFormat }

        var buffer = ByteBuffer(data: data)
        let magic = "openssh-key-v1"
        guard buffer.readString(length: magic.utf8.count) == magic,
              buffer.readInteger(as: UInt8.self) == 0,
              let cipher = Self.readString(&buffer),
              Self.readString(&buffer) != nil, // kdf name
              Self.readString(&buffer) != nil, // kdf options
              buffer.readInteger(as: UInt32.self) == 1,
              let publicKeyLength = buffer.readInteger(as: UInt32.self),
              var publicKey = buffer.readSlice(length: Int(publicKeyLength)),
              let keyType = Self.readString(&publicKey)
        else {
            throw SSHKeyError.invalidFormat
        }
        self.cipher = cipher
        self.keyType = keyType
    }

    private static func readString(_ buffer: inout ByteBuffer) -> String? {
        guard let length = buffer.readInteger(as: UInt32.self) else { return nil }
        return buffer.readString(length: Int(length))
    }
}
