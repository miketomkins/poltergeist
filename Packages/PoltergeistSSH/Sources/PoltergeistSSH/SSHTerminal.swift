import Foundation
import NIOCore
import NIOSSH
import Citadel
import PoltergeistCore

/// Where to open a terminal.
public struct SSHTarget: Sendable, Equatable {
    public var host: String
    public var port: Int
    public var username: String

    public init(host: String, port: Int, username: String) {
        self.host = host
        self.port = port
        self.username = username
    }
}

/// Why a terminal could not be opened. Host key problems are reported before any password
/// is sent: SSH authenticates the server's key during key exchange, ahead of user login.
public enum SSHTerminalError: Error, Equatable, Sendable {
    /// No key trusted yet; `presentedKey` is the server's key in OpenSSH form.
    case hostKeyNotTrusted(presentedKey: String)
    /// The server's key differs from the trusted one.
    case hostKeyChanged(presentedKey: String)
    /// The server rejected the username with the one method offered (password or key). A
    /// server that doesn't accept that method ends up here too: Citadel asks the
    /// authentication delegate once, so the server's list of accepted methods (sent after
    /// the first attempt) never reaches it. Nothing else is tried.
    case authenticationFailed
    /// Network or protocol failure, with a short description.
    case connectionFailed(String)
}

/// One interactive shell on a pseudo-terminal over SSH.
///
/// Output arrives on `onOutput` (from a background task); `send` and `resize` may be called
/// from any thread. The session ends when the remote shell exits, the connection drops, or
/// `close()` is called; `onClose` then runs once, with nil for a clean end.
public final class SSHTerminal: @unchecked Sendable {
    private enum Input {
        case bytes([UInt8])
        case resize(columns: Int, rows: Int)
    }

    /// The host key this session was opened with (already trusted).
    public let hostKey: String

    private let client: SSHClient
    private let input: AsyncStream<Input>.Continuation
    private let lock = NSLock()
    private var task: Task<Void, Never>?
    private var closeHandler: (@Sendable (Error?) -> Void)?

    private init(client: SSHClient, hostKey: String, input: AsyncStream<Input>.Continuation) {
        self.client = client
        self.hostKey = hostKey
        self.input = input
    }

    /// Connects, checks the host key against `trustedHostKey`, signs in with `login` (and
    /// nothing else), and starts a login shell on an `xterm-256color` pseudo-terminal of the
    /// given size.
    public static func open(
        target: SSHTarget,
        login: SSHLogin,
        trustedHostKey: String?,
        columns: Int,
        rows: Int,
        connectTimeout: TimeAmount = .seconds(15),
        onOutput: @escaping @Sendable ([UInt8]) -> Void,
        onClose: @escaping @Sendable (Error?) -> Void
    ) async throws -> SSHTerminal {
        let validator = PinningHostKeyValidator(trusted: trustedHostKey)
        let authentication = SingleMethodAuthentication(username: target.username, login: login)
        let client: SSHClient
        do {
            client = try await SSHClient.connect(
                host: target.host,
                port: target.port,
                authenticationMethod: .custom(authentication),
                hostKeyValidator: .custom(validator),
                reconnect: .never,
                connectTimeout: connectTimeout
            )
        } catch {
            throw classify(error, validator: validator, authentication: authentication)
        }
        guard let hostKey = validator.acceptedKey else {
            try? await client.close()
            throw SSHTerminalError.connectionFailed("The server's key was not checked.")
        }

        let (stream, continuation) = AsyncStream<Input>.makeStream()
        let terminal = SSHTerminal(client: client, hostKey: hostKey, input: continuation)
        terminal.closeHandler = onClose
        let ready = ReadySignal()

        terminal.task = Task {
            var endError: Error?
            do {
                let request = SSHChannelRequestEvent.PseudoTerminalRequest(
                    wantReply: true,
                    term: "xterm-256color",
                    terminalCharacterWidth: max(columns, 1),
                    terminalRowHeight: max(rows, 1),
                    terminalPixelWidth: 0,
                    terminalPixelHeight: 0,
                    terminalModes: SSHTerminalModes([:])
                )
                let environment = [SSHChannelRequestEvent.EnvironmentRequest(
                    wantReply: false, name: "LANG", value: "en_US.UTF-8")]
                try await client.withPTY(request, environment: environment) { inbound, outbound in
                    ready.signal(nil)
                    try await withThrowingTaskGroup(of: Void.self) { group in
                        group.addTask {
                            for try await chunk in inbound {
                                switch chunk {
                                case .stdout(let buffer), .stderr(let buffer):
                                    onOutput(Array(buffer.readableBytesView))
                                }
                            }
                        }
                        group.addTask {
                            for await item in stream {
                                switch item {
                                case .bytes(let bytes):
                                    try await outbound.write(ByteBuffer(bytes: bytes))
                                case .resize(let columns, let rows):
                                    try await outbound.changeSize(cols: columns, rows: rows,
                                                                  pixelWidth: 0, pixelHeight: 0)
                                }
                            }
                        }
                        // Whichever side ends first (shell exit, or close()) ends the session.
                        try await group.next()
                        group.cancelAll()
                    }
                }
            } catch is CancellationError {
                endError = nil
            } catch is SSHClient.CommandFailed {
                // A shell that exits non-zero is still a normal end of the session.
                endError = nil
            } catch ChannelError.alreadyClosed {
                // The shell exited (or close() ran) before Citadel closed the channel itself.
                endError = nil
            } catch {
                endError = error
            }
            ready.signal(endError ?? SSHTerminalError.connectionFailed("The shell ended before it started."))
            try? await client.close()
            terminal.finish(endError)
        }

        if let failure = await ready.wait() {
            terminal.close()
            throw SSHTerminalError.connectionFailed(describe(failure))
        }
        return terminal
    }

    /// Sends keystrokes or pasted text to the shell.
    public func send(_ bytes: [UInt8]) {
        guard !bytes.isEmpty else { return }
        input.yield(.bytes(bytes))
    }

    /// Tells the remote side the terminal's new size.
    public func resize(columns: Int, rows: Int) {
        input.yield(.resize(columns: max(columns, 1), rows: max(rows, 1)))
    }

    /// Ends the session. `onClose` runs with nil.
    public func close() {
        input.finish()
        lock.lock()
        let task = self.task
        lock.unlock()
        task?.cancel()
        Task { [client] in try? await client.close() }
    }

    /// Ends the session and returns once the connection is closed.
    public func closeAndWait() async {
        input.finish()
        lock.lock()
        let task = self.task
        lock.unlock()
        task?.cancel()
        try? await client.close()
        await task?.value
    }

    private func finish(_ error: Error?) {
        lock.lock()
        let handler = closeHandler
        closeHandler = nil
        lock.unlock()
        handler?(error)
    }

    // MARK: Errors

    static func classify(_ error: Error, validator: PinningHostKeyValidator,
                         authentication: SingleMethodAuthentication) -> SSHTerminalError {
        if let rejected = validator.rejection {
            return rejected
        }
        if authentication.attempted {
            return .authenticationFailed
        }
        if let known = error as? SSHTerminalError {
            return known
        }
        return .connectionFailed(describe(error))
    }

    /// Short, human description of a connection error.
    public static func describe(_ error: Error) -> String {
        if let known = error as? SSHTerminalError {
            switch known {
            case .connectionFailed(let message): return message
            default: return String(describing: known)
            }
        }
        if let channel = error as? ChannelError {
            switch channel {
            case .connectTimeout: return "The connection timed out."
            default: break
            }
        }
        let text = (error as NSError).localizedDescription
        let lowered = text.lowercased()
        if lowered.contains("connection refused") {
            return "The computer refused the connection. Check that SSH is turned on."
        }
        return text
    }
}

/// Lets `open` wait until the shell is running (or failed) before returning.
private final class ReadySignal: @unchecked Sendable {
    private let lock = NSLock()
    private var result: Error??
    private var waiter: CheckedContinuation<Error?, Never>?

    func signal(_ error: Error?) {
        lock.lock()
        guard result == nil else { lock.unlock(); return }
        result = .some(error)
        let pending = waiter
        waiter = nil
        lock.unlock()
        pending?.resume(returning: error)
    }

    func wait() async -> Error? {
        await withCheckedContinuation { continuation in
            lock.lock()
            if let result {
                lock.unlock()
                continuation.resume(returning: result)
            } else {
                waiter = continuation
                lock.unlock()
            }
        }
    }
}

/// Accepts only the trusted key; records what the server presented.
final class PinningHostKeyValidator: NIOSSHClientServerAuthenticationDelegate, @unchecked Sendable {
    private let trusted: String?
    private let lock = NSLock()
    private var _accepted: String?
    private var _rejection: SSHTerminalError?

    init(trusted: String?) {
        self.trusted = trusted
    }

    var acceptedKey: String? { lock.withLock { _accepted } }
    var rejection: SSHTerminalError? { lock.withLock { _rejection } }

    func validateHostKey(hostKey: NIOSSHPublicKey, validationCompletePromise: EventLoopPromise<Void>) {
        let presented = String(openSSHPublicKey: hostKey)
        switch HostKeyTrust.decision(presented: presented, trusted: trusted) {
        case .trusted:
            lock.withLock { _accepted = presented }
            validationCompletePromise.succeed(())
        case .askToTrust:
            lock.withLock { _rejection = .hostKeyNotTrusted(presentedKey: presented) }
            validationCompletePromise.fail(SSHTerminalError.hostKeyNotTrusted(presentedKey: presented))
        case .changed:
            lock.withLock { _rejection = .hostKeyChanged(presentedKey: presented) }
            validationCompletePromise.fail(SSHTerminalError.hostKeyChanged(presentedKey: presented))
        }
    }
}

/// Offers the one chosen method (password or key) once and records that it did, so a
/// failure after it is reported as a rejected login rather than a network error. Never
/// offers a second method: a rejected key does not fall back to a password.
final class SingleMethodAuthentication: NIOSSHClientUserAuthenticationDelegate, @unchecked Sendable {
    private let username: String
    private let login: SSHLogin
    private let lock = NSLock()
    private var _attempted = false

    init(username: String, login: SSHLogin) {
        self.username = username
        self.login = login
    }

    var attempted: Bool { lock.withLock { _attempted } }

    func nextAuthenticationType(
        availableMethods: NIOSSHAvailableUserAuthenticationMethods,
        nextChallengePromise: EventLoopPromise<NIOSSHUserAuthenticationOffer?>
    ) {
        let alreadyTried: Bool = lock.withLock {
            defer { _attempted = true }
            return _attempted
        }
        let offer: NIOSSHUserAuthenticationOffer.Offer
        let method: NIOSSHAvailableUserAuthenticationMethods
        switch login {
        case .password(let password):
            offer = .password(.init(password: password))
            method = .password
        case .key(let key):
            offer = .privateKey(.init(privateKey: key.nioKey))
            method = .publicKey
        }
        guard !alreadyTried, availableMethods.contains(method) else {
            // Nothing else to offer: the connection fails with an authentication error.
            nextChallengePromise.succeed(nil)
            return
        }
        nextChallengePromise.succeed(NIOSSHUserAuthenticationOffer(
            username: username, serviceName: "", offer: offer))
    }
}
