import Foundation
import Observation
import PoltergeistCore
import PoltergeistSSH

/// Asks the user to trust a computer's SSH key the first time a terminal connects to it.
struct HostKeyTrustRequest: Identifiable, Equatable {
    let id = UUID()
    let key: String
    let fingerprint: String
    let keyType: String
}

/// Shown when the computer presents a different key than the one trusted.
struct HostKeyChange: Identifiable, Equatable {
    let id = UUID()
    let fingerprint: String
}

/// Drives one terminal: host key trust, sign-in, the live SSH shell, and its end.
/// Everything here runs on the main actor; SSH callbacks hop over before touching state.
@MainActor
@Observable
final class TerminalSession {
    enum State: Equatable {
        case idle
        case connecting
        case connected
        /// The session ended; `reconnectable` is false only when retrying can't help.
        case ended(title: String, message: String, reconnectable: Bool)
    }

    private(set) var state: State = .idle
    var trustRequest: HostKeyTrustRequest?
    var keyChange: HostKeyChange?
    var credentialRequest: CredentialRequest?

    /// The entry as last saved here (trusted key, username), so later steps see updates.
    private(set) var screen: SavedScreen
    private let credentials: CredentialStore
    private var terminal: SSHTerminal?
    private var attempt = 0
    private var pendingPassword: String?
    private var pendingUsername: String?
    private var savePendingPassword = false
    private var size: (columns: Int, rows: Int) = (80, 24)

    /// Writes bytes from the shell to the terminal view.
    var output: (([UInt8]) -> Void)?
    /// Saves a changed entry (trusted key, username) to the library.
    var onUpdate: ((SavedScreen) -> Void)?
    /// Called each time the shell starts, so the library records real connections only.
    var onConnected: (() -> Void)?

    init(screen: SavedScreen, credentials: CredentialStore) {
        self.screen = screen
        self.credentials = credentials
    }

    var isConnected: Bool { state == .connected }

    // MARK: Flow

    /// Starts (or restarts) the connection. A computer with no trusted key is asked for its key
    /// first; no password is sent before the user trusts it.
    func connect() {
        shutdownTerminal()
        attempt += 1
        state = .connecting
        trustRequest = nil
        keyChange = nil
        credentialRequest = nil
        let username = pendingUsername ?? screen.effectiveSSHUsername
        if screen.sshHostKey == nil {
            open(username: username, password: "", attempt: attempt)
            return
        }
        guard let password = pendingPassword ?? storedPassword(), !username.isEmpty else {
            askForCredentials(error: nil)
            return
        }
        open(username: username, password: password, attempt: attempt)
    }

    func trust() {
        guard let request = trustRequest else { return }
        trustRequest = nil
        var updated = screen
        updated.sshHostKey = request.key
        save(updated)
        connect()
    }

    func declineTrust() {
        trustRequest = nil
        end(title: "Not Connected",
            message: "The \(screen.os.computerNoun)'s key was not trusted, so nothing was sent.",
            reconnectable: true)
    }

    func dismissKeyChange() {
        keyChange = nil
    }

    func submitCredentials(username: String, password: String, savePassword: Bool) {
        credentialRequest = nil
        pendingUsername = username
        pendingPassword = password
        savePendingPassword = savePassword
        connect()
    }

    func cancelCredentials() {
        credentialRequest = nil
        end(title: "Not Connected", message: "Sign-in was cancelled.", reconnectable: true)
    }

    func send(_ bytes: [UInt8]) {
        terminal?.send(bytes)
    }

    func resize(columns: Int, rows: Int) {
        guard columns != size.columns || rows != size.rows else { return }
        size = (columns, rows)
        terminal?.resize(columns: columns, rows: rows)
    }

    /// Ends the session because the app is going to the background, and waits until the
    /// connection is closed so the remote shell sees a clean hang-up before suspension.
    func disconnect(message: String) async {
        guard state == .connected || state == .connecting else { return }
        attempt += 1
        let terminal = self.terminal
        self.terminal = nil
        end(title: "Disconnected", message: message, reconnectable: true)
        await terminal?.closeAndWait()
    }

    func shutdown() {
        attempt += 1
        shutdownTerminal()
        output = nil
        onUpdate = nil
        onConnected = nil
    }

    // MARK: Private

    private func open(username: String, password: String, attempt: Int) {
        let target = SSHTarget(host: screen.host, port: screen.sshPort, username: username)
        let trusted = screen.sshHostKey
        let (columns, rows) = size
        Task { @MainActor [weak self] in
            do {
                let terminal = try await SSHTerminal.open(
                    target: target, password: password, trustedHostKey: trusted,
                    columns: columns, rows: rows,
                    onOutput: { bytes in
                        Task { @MainActor [weak self] in
                            guard let self, self.attempt == attempt else { return }
                            self.output?(bytes)
                        }
                    },
                    onClose: { error in
                        Task { @MainActor [weak self] in
                            self?.remoteEnded(error, attempt: attempt)
                        }
                    })
                guard let self, self.attempt == attempt else {
                    terminal.close()
                    return
                }
                self.connected(terminal, username: username, password: password)
            } catch {
                guard let self, self.attempt == attempt else { return }
                self.failed(error)
            }
        }
    }

    private func connected(_ terminal: SSHTerminal, username: String, password: String) {
        self.terminal = terminal
        if savePendingPassword, pendingPassword != nil {
            rememberLogin(username: username, password: password)
        }
        pendingPassword = nil
        pendingUsername = nil
        savePendingPassword = false
        state = .connected
        terminal.resize(columns: size.columns, rows: size.rows)
        onConnected?()
    }

    private func failed(_ error: Error) {
        let noun = screen.os.computerNoun
        switch error as? SSHTerminalError {
        case .hostKeyNotTrusted(let key):
            let parsed = OpenSSHPublicKey(key)
            trustRequest = HostKeyTrustRequest(
                key: key,
                fingerprint: parsed?.sha256Fingerprint ?? key,
                keyType: parsed?.displayType ?? "")
        case .hostKeyChanged(let key):
            keyChange = HostKeyChange(fingerprint: OpenSSHPublicKey(key)?.sha256Fingerprint ?? key)
            end(title: "Not Connected",
                message: "\(screen.name) answered with a different key than the one you trusted. No password was sent.",
                reconnectable: false)
        case .authenticationFailed:
            pendingPassword = nil
            askForCredentials(error: "The username or password was not accepted. If this \(noun) only allows SSH keys, password sign-in won't work yet.")
        case .connectionFailed(let message):
            end(title: "Connection Failed", message: message, reconnectable: true)
        case nil:
            end(title: "Connection Failed", message: error.localizedDescription, reconnectable: true)
        }
    }

    private func remoteEnded(_ error: Error?, attempt: Int) {
        guard self.attempt == attempt, state == .connected else { return }
        terminal = nil
        if let error {
            end(title: "Disconnected", message: SSHTerminal.describe(error), reconnectable: true)
        } else {
            end(title: "Session Ended", message: "The shell on \(screen.name) has exited.", reconnectable: true)
        }
    }

    private func askForCredentials(error: String?) {
        state = .connecting
        credentialRequest = CredentialRequest(
            requiresUsername: true,
            suggestedUsername: pendingUsername ?? screen.effectiveSSHUsername,
            errorMessage: error)
    }

    private func end(title: String, message: String, reconnectable: Bool) {
        state = .ended(title: title, message: message, reconnectable: reconnectable)
    }

    private func storedPassword() -> String? {
        guard let stored = try? credentials.password(for: screen.id, kind: screen.sshCredentialKind),
              !stored.isEmpty else { return nil }
        return stored
    }

    /// Saves a password typed at the prompt. A username typed there becomes the entry's
    /// terminal username, so the password lands in the matching Keychain item.
    private func rememberLogin(username: String, password: String) {
        var updated = screen
        if username != updated.effectiveSSHUsername {
            if updated.screenEnabled {
                updated.sshUsername = username
            } else {
                updated.username = username
            }
        }
        try? credentials.setPassword(password, for: updated.id, kind: updated.sshCredentialKind)
        if updated != screen { save(updated) }
    }

    private func save(_ updated: SavedScreen) {
        screen = updated
        onUpdate?(updated)
    }

    private func shutdownTerminal() {
        terminal?.close()
        terminal = nil
    }
}
