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

/// How the terminal signs in to a computer, resolved from its saved choice (#94).
enum TerminalLogin {
    case password
    case key(SSHPrivateKey, name: String)
    /// The chosen key is no longer saved; `fingerprint` identifies it for the message.
    case missing(fingerprint: String)
    /// The key is saved but the Keychain couldn't be read (for example, locked).
    case unreadable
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
    var loginSaveError: String?

    /// The entry as last saved here (trusted key, username), so later steps see updates.
    private(set) var screen: SavedScreen
    private let credentials: CredentialStore
    private let resolveLogin: (SavedScreen) -> TerminalLogin
    /// Name of the key the current attempt signs in with; nil for a password.
    private var keyName: String?
    private var terminal: SSHTerminal?
    private var attempt = 0
    private var pendingPassword: String?
    private var pendingUsername: String?
    private var savePendingPassword = false
    private var size: (columns: Int, rows: Int) = (80, 24)

    /// Writes bytes from the shell to the terminal view.
    var output: (([UInt8]) -> Void)?
    /// Saves a changed entry (trusted key, username) to the library.
    var onUpdate: ((SavedScreen) -> Bool)?
    /// Called each time the shell starts, so the library records real connections only.
    var onConnected: (() -> Void)?

    init(screen: SavedScreen, credentials: CredentialStore,
         resolveLogin: @escaping (SavedScreen) -> TerminalLogin = { _ in .password }) {
        self.screen = screen
        self.credentials = credentials
        self.resolveLogin = resolveLogin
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
        keyName = nil
        let username = pendingPassword == nil ? screen.effectiveSSHUsername : (pendingUsername ?? screen.effectiveSSHUsername)
        let login = resolveLogin(screen)
        switch login {
        case .missing(let fingerprint):
            // Never fall back to a password: the user chose a key for this computer.
            end(title: "SSH Key Missing",
                message: "The key chosen for \(screen.name) (\(fingerprint)) is no longer saved on this device. Import it again, or choose another key or Password in Edit Computer. Nothing was sent.",
                reconnectable: false)
            return
        case .unreadable:
            end(title: "SSH Key Unavailable",
                message: "The key couldn't be read from the Keychain. Unlock your device and try again. Nothing was sent.",
                reconnectable: true)
            return
        case .password, .key:
            break
        }
        if screen.sshHostKey == nil {
            // Learn the host key first. Validation fails before any sign-in is attempted.
            open(username: username, login: .password(""), attempt: attempt)
            return
        }
        if case .key(let key, let name) = login {
            guard !username.isEmpty else {
                end(title: "Username Needed",
                    message: "Add the SSH username for \(screen.name) in Edit Computer.", reconnectable: false)
                return
            }
            keyName = name
            open(username: username, login: .key(key), attempt: attempt)
            return
        }
        do {
            guard let password = try pendingPassword ?? credentials.password(for: screen.id, kind: screen.sshCredentialKind),
                  !password.isEmpty, !username.isEmpty else {
                askForCredentials(error: nil)
                return
            }
            open(username: username, login: .password(password), attempt: attempt)
        } catch {
            askForCredentials(error: "Could not read the Keychain. Enter a password to sign in once or cancel and retry.")
        }
    }

    func trust() {
        guard let request = trustRequest else { return }
        trustRequest = nil
        var updated = screen
        updated.sshHostKey = request.key
        guard save(updated) else {
            end(title: "Trusted Key Not Saved", message: "Check available storage and try connecting again.",
                reconnectable: true)
            return
        }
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
        clearSignIn()
        attempt += 1
        shutdownTerminal()
        output = nil
        onUpdate = nil
        onConnected = nil
    }

    // MARK: Private

    private func open(username: String, login: SSHLogin, attempt: Int) {
        let target = SSHTarget(host: screen.host, port: screen.sshPort, username: username)
        let trusted = screen.sshHostKey
        let (columns, rows) = size
        Task { @MainActor [weak self] in
            do {
                let terminal = try await SSHTerminal.open(
                    target: target, login: login, trustedHostKey: trusted,
                    columns: columns, rows: rows,
                    onOutput: { [weak self] bytes in
                        Task { @MainActor [weak self] in
                            guard let self, self.attempt == attempt else { return }
                            self.output?(bytes)
                        }
                    },
                    onClose: { [weak self] error in
                        Task { @MainActor [weak self] in
                            self?.remoteEnded(error, attempt: attempt)
                        }
                    })
                guard let self, self.attempt == attempt else {
                    terminal.close()
                    return
                }
                self.connected(terminal, username: username, login: login)
            } catch {
                guard let self, self.attempt == attempt else { return }
                self.failed(error)
            }
        }
    }

    private func connected(_ terminal: SSHTerminal, username: String, login: SSHLogin) {
        self.terminal = terminal
        if savePendingPassword, pendingPassword != nil, case .password(let password) = login {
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
            savePendingPassword = false
            if let keyName {
                // Key sign-in never turns into a password prompt.
                end(title: "Key Not Accepted",
                    message: "\(screen.name) didn't accept the key \u{201C}\(keyName)\u{201D} for \(screen.effectiveSSHUsername). Add its public key to ~/.ssh/authorized_keys on the \(noun), or choose Password in Edit Computer.",
                    reconnectable: true)
            } else {
                askForCredentials(error: "The username or password was not accepted. If this \(noun) only allows SSH keys, choose SSH Key in Edit Computer.")
            }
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

    private func clearSignIn() {
        pendingUsername = nil
        pendingPassword = nil
        savePendingPassword = false
        credentialRequest = nil
        trustRequest = nil
    }

    private func end(title: String, message: String, reconnectable: Bool) {
        clearSignIn()
        state = .ended(title: title, message: message, reconnectable: reconnectable)
    }

    private func rememberLogin(username: String, password: String) {
        do {
            try screen.rememberTerminalLogin(username: username, password: password,
                                             in: credentials, commit: save)
        } catch CredentialChangeError.rollbackFailed {
            loginSaveError = "Could not restore all saved passwords. Check both logins before reconnecting."
        } catch {
            loginSaveError = "You can keep working. To retry, check available storage and save the login next time you connect."
        }
    }

    private func save(_ updated: SavedScreen) -> Bool {
        guard onUpdate?(updated) == true else { return false }
        screen = updated
        return true
    }

    private func shutdownTerminal() {
        terminal?.close()
        terminal = nil
    }
}
