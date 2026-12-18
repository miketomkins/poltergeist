import SwiftUI
import PoltergeistCore

/// Sheet used both to create a new computer and to edit an existing one, built from the shared
/// icon rows in `App/Shared/IconRows.swift`.
@MainActor
struct ConnectionEditorView: View {
    let store: LibraryStore
    let credentials: CredentialStore
    let sshKeys: SSHKeyMaterialStore
    let draft: SavedScreen
    let isNew: Bool

    @Environment(\.dismiss) private var dismiss

    @State private var name: String
    @State private var host: String
    @State private var portText: String
    @State private var os: RemoteOS
    @State private var username: String
    @State private var password: String = ""
    @State private var groupID: UUID?
    @State private var controlMode: ControlMode
    @State private var observeOnly: Bool
    @State private var clipboardSync: Bool
    @State private var screenEnabled: Bool
    @State private var sshEnabled: Bool
    @State private var sshPortText: String
    @State private var sshUsername: String
    @State private var forgetHostKey = false
    @State private var allowsUnauthenticated: Bool
    @State private var reviewPasswords = false

    @State private var didLoadPassword = false
    @State private var loadedPassword = ""
    @State private var hasStoredPassword = false
    @State private var removeStoredPassword = false
    @State private var hasSeparateSSHPassword = false
    @State private var removeSeparateSSH = false
    @State private var errorMessage: String?

    /// How Terminal signs in (#94). Screen always uses the password.
    private enum TerminalSignIn: Hashable { case password, key }
    @State private var terminalSignIn: TerminalSignIn
    /// The chosen key's public key. May name a key that is no longer saved.
    @State private var keySelection: String?
    @State private var showsSSHKeys = false

    init(store: LibraryStore, credentials: CredentialStore, sshKeys: SSHKeyMaterialStore,
         draft: SavedScreen, isNew: Bool) {
        self.store = store
        self.credentials = credentials
        self.sshKeys = sshKeys
        _terminalSignIn = State(initialValue: draft.sshIdentityKey == nil ? .password : .key)
        _keySelection = State(initialValue: draft.sshIdentityKey)
        self.draft = draft
        self.isNew = isNew
        _allowsUnauthenticated = State(initialValue: draft.allowsUnauthenticated)
        _name = State(initialValue: draft.name)
        _host = State(initialValue: draft.host)
        _portText = State(initialValue: String(draft.port))
        _os = State(initialValue: draft.os)
        _username = State(initialValue: draft.username)
        _groupID = State(initialValue: draft.groupID)
        _controlMode = State(initialValue: draft.controlMode)
        _observeOnly = State(initialValue: draft.observeOnly)
        _clipboardSync = State(initialValue: draft.clipboardSync)
        _screenEnabled = State(initialValue: draft.screenEnabled)
        _sshEnabled = State(initialValue: draft.sshEnabled)
        _sshPortText = State(initialValue: String(draft.sshPort))
        _sshUsername = State(initialValue: draft.sshUsername)
    }

    // MARK: Validation

    private var form: ComputerAccessForm {
        ComputerAccessForm(name: name, host: host, screenEnabled: screenEnabled, sshEnabled: sshEnabled,
                           screenPortText: portText, sshPortText: sshPortText)
    }

    private var selectedKey: SSHKeyRecord? {
        keySelection.flatMap { store.sshKey(withPublicKey: $0) }
    }

    private var usesKey: Bool { sshEnabled && terminalSignIn == .key }

    /// A chosen key that was deleted. Saving stays blocked: no silent switch to a password.
    private var keyIsMissing: Bool { usesKey && keySelection != nil && selectedKey == nil }

    private var effectiveSSHUsername: String {
        let override = sshUsername.trimmingCharacters(in: .whitespacesAndNewlines)
        if screenEnabled && !override.isEmpty { return override }
        return username.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var keyChoiceComplete: Bool {
        !usesKey || (selectedKey != nil && !effectiveSSHUsername.isEmpty)
    }

    private var sortedKeys: [SSHKeyRecord] {
        store.sshKeys.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    private var trimmedName: String {
        name.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var sortedGroups: [ScreenGroup] {
        store.groups.sorted {
            if $0.sortIndex != $1.sortIndex { return $0.sortIndex < $1.sortIndex }
            return $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
        }
    }

    /// The trusted key is shown only while it would survive a save: editing the host clears it.
    private var trustedKey: OpenSSHPublicKey? {
        guard sshEnabled, form.sshPort == draft.sshPort, !forgetHostKey, let key = draft.sshHostKey else { return nil }
        let unchangedHost = host.trimmingCharacters(in: .whitespacesAndNewlines)
            .caseInsensitiveCompare(draft.host.trimmingCharacters(in: .whitespacesAndNewlines)) == .orderedSame
        return unchangedHost ? OpenSSHPublicKey(key) : nil
    }

    // MARK: Body

    var body: some View {
        IconRowPage {
            IconRowGroup("Details") {
                IconTextFieldRow(title: "Name", systemImage: "textformat", prompt: "Required", text: $name)
                    .textInputAutocapitalization(.words)
                RowDivider()
                IconPickerRow(title: "Operating System", systemImage: "desktopcomputer",
                              selection: $os, valueLabel: os.displayName) {
                    ForEach(RemoteOS.allCases, id: \.self) { option in
                        Text(option.displayName).tag(option)
                    }
                }
                RowDivider()
                IconPickerRow(title: "Group", systemImage: "folder",
                              selection: $groupID, valueLabel: groupName) {
                    Text("None").tag(UUID?.none)
                    ForEach(sortedGroups) { group in
                        Text(group.name).tag(Optional(group.id))
                    }
                }
            }

            IconRowGroup("Access") {
                IconToggleRow(title: "Screen", systemImage: "display", isOn: $screenEnabled.animation())
                RowDivider()
                IconToggleRow(title: "Terminal", systemImage: "apple.terminal", isOn: $sshEnabled.animation())
                if trustedKey != nil {
                    RowDivider()
                    ActionRow(title: "Forget Trusted Key", role: .destructive) {
                        forgetHostKey = true
                    }
                }
            } footer: {
                accessFooter
            }

            IconRowGroup("Connection") {
                IconTextFieldRow(title: "Host", systemImage: "network",
                                 prompt: "IP Address or Hostname", text: $host)
                    .keyboardType(.URL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                if screenEnabled {
                    RowDivider()
                    IconTextFieldRow(title: "Screen Port", systemImage: "number", prompt: "5900", text: $portText)
                        .keyboardType(.numberPad)
                }
                if sshEnabled {
                    RowDivider()
                    IconTextFieldRow(title: "SSH Port", systemImage: "number", prompt: "22", text: $sshPortText)
                        .keyboardType(.numberPad)
                }
            } footer: {
                connectionFooter
            }

            IconRowGroup("Authentication") {
                IconTextFieldRow(title: "Username", systemImage: "person",
                                 prompt: os.usernamePrompt, text: $username)
                    .textContentType(.username)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                RowDivider()
                IconTextFieldRow(title: "Password", systemImage: "key",
                                 prompt: "Ask if Required", text: $password, isSecure: true)
                if hasStoredPassword && !removeStoredPassword {
                    RowDivider()
                    ActionRow(title: hasSeparateSSHPassword ? "Remove Main Password" : "Remove Saved Password",
                              role: .destructive) {
                        removeStoredPassword = true
                        password = ""
                    }
                }
                if hasSeparateSSHPassword && !removeSeparateSSH {
                    RowDivider()
                    ActionRow(title: "Remove Separate SSH Password", role: .destructive) {
                        removeSeparateSSH = true
                    }
                }
            } footer: {
                Text(authenticationFooter)
            }

            if sshEnabled {
                terminalSignInGroup
            }

            if screenEnabled {
                IconRowGroup("Behavior") {
                    IconPickerRow(title: "Control Mode", systemImage: "hand.point.up.left",
                                  selection: $controlMode, valueLabel: controlMode.poltergeistLabel) {
                        ForEach(ControlMode.allCases, id: \.self) { mode in
                            Text(mode.poltergeistLabel).tag(mode)
                        }
                    }
                    RowDivider()
                    IconToggleRow(title: "Observe Only", systemImage: "eye", isOn: $observeOnly)
                    RowDivider()
                    IconToggleRow(title: "Clipboard Sync", systemImage: "doc.on.clipboard", isOn: $clipboardSync)
                        .disabled(observeOnly || allowsUnauthenticated)
                    RowDivider()
                    IconToggleRow(title: "Allow Unauthenticated", systemImage: "exclamationmark.shield",
                                  isOn: $allowsUnauthenticated)
                } footer: {
                    Text(behaviorFooter)
                }
            }
        }
        .safeAreaInset(edge: .top, spacing: 0) { header }
        .onAppear { loadPasswordIfNeeded() }
        .sheet(isPresented: $showsSSHKeys) {
            SSHKeysView(store: store, keys: sshKeys)
        }
        .onChange(of: store.sshKeys) { _, keys in
            // After importing the first key, pick it so the user doesn't have to.
            if terminalSignIn == .key, keySelection == nil, keys.count == 1 {
                keySelection = keys[0].publicKey
            }
        }
        .onChange(of: host) { old, new in
            if old.trimmingCharacters(in: .whitespacesAndNewlines)
                .caseInsensitiveCompare(new.trimmingCharacters(in: .whitespacesAndNewlines)) != .orderedSame {
                allowsUnauthenticated = false
            }
        }
        .onChange(of: portText) { _, _ in allowsUnauthenticated = false }
        .onChange(of: screenEnabled) { _, enabled in
            if !enabled { allowsUnauthenticated = false }
        }
        .onChange(of: allowsUnauthenticated) { _, enabled in
            if enabled { clipboardSync = false }
        }
        .confirmationDialog("Use saved passwords for the changed login?",
                            isPresented: $reviewPasswords, titleVisibility: .visible) {
            Button("Forget Saved Passwords", role: .destructive) { save(choice: .forget) }
            Button("Keep Applicable Passwords") { save(choice: .keep) }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Only keep passwords if you trust this destination and its accounts. Switching between shared and separate logins clears the separate Terminal password. Your edits to the main password still apply.")
        }
        .alert(
            "Computer Settings",
            isPresented: Binding(
                get: { errorMessage != nil },
                set: { if !$0 { errorMessage = nil } }
            )
        ) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(errorMessage ?? "")
        }
    }

    private var terminalSignInGroup: some View {
        IconRowGroup("Terminal Sign-In") {
            if screenEnabled {
                IconTextFieldRow(title: "SSH Username", systemImage: "apple.terminal",
                                 prompt: "Same as Above", text: $sshUsername)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                RowDivider()
            }
            IconPickerRow(title: "Sign In With", systemImage: "person.badge.key",
                          selection: $terminalSignIn.animation(),
                          valueLabel: terminalSignIn == .key ? "SSH Key" : "Password") {
                Text("Password").tag(TerminalSignIn.password)
                Text("SSH Key").tag(TerminalSignIn.key)
            }
            if terminalSignIn == .key {
                RowDivider()
                IconPickerRow(title: "Key", systemImage: "key.horizontal",
                              selection: Binding(get: { selectedKey?.publicKey },
                                                 set: { keySelection = $0 }),
                              valueLabel: selectedKey?.name ?? "Choose\u{2026}") {
                    Text("Choose\u{2026}").tag(String?.none)
                    ForEach(sortedKeys) { record in
                        Text(record.name).tag(Optional(record.publicKey))
                    }
                }
                if let selectedKey {
                    RowDivider()
                    VStack(alignment: .leading, spacing: 4) {
                        Text(selectedKey.displayType)
                        Text(selectedKey.fingerprint)
                            .font(.footnote.monospaced())
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityIdentifier(AXID.Keys.fingerprint)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .accessibilityElement(children: .combine)
                }
                RowDivider()
                ActionRow(title: "Manage SSH Keys\u{2026}") { showsSSHKeys = true }
            }
        } footer: {
            terminalSignInFooter
        }
    }

    @ViewBuilder
    private var terminalSignInFooter: some View {
        if terminalSignIn == .password {
            Text("Terminal signs in with the password above, or asks when none is saved.")
        } else if keyIsMissing {
            let fingerprint = keySelection.flatMap(OpenSSHPublicKey.init)?.sha256Fingerprint ?? ""
            Text("The chosen key (\(fingerprint)) is no longer saved. Choose another key, import it again, or switch to Password.")
                .foregroundStyle(.red)
                .accessibilityIdentifier(AXID.Keys.editorError)
        } else if selectedKey == nil {
            Text(store.sshKeys.isEmpty
                 ? "Import a key with Manage SSH Keys, then choose it here."
                 : "Choose a key.")
                .foregroundStyle(.red)
                .accessibilityIdentifier(AXID.Keys.editorError)
        } else if effectiveSSHUsername.isEmpty {
            Text("Enter a username to sign in with a key.")
                .foregroundStyle(.red)
                .accessibilityIdentifier(AXID.Keys.editorError)
        } else {
            Text(screenEnabled
                 ? "Terminal signs in only with this key and never tries the password. Screen keeps using the password."
                 : "Terminal signs in only with this key and never tries a password.")
        }
    }

    @ViewBuilder
    private var accessFooter: some View {
        if !form.hasAccess {
            Text("Turn on Screen, Terminal or both.")
                .foregroundStyle(.red)
        } else if let trustedKey {
            Text("Terminal trusts this \(os.computerNoun)'s key \(trustedKey.sha256Fingerprint). Forget it if the \(os.computerNoun) was reinstalled.")
        } else if forgetHostKey {
            Text("The trusted key will be forgotten when you save. The next terminal connection asks again.")
        } else {
            Text("Screen shows the desktop. Terminal opens a command line over SSH.")
        }
    }

    @ViewBuilder
    private var connectionFooter: some View {
        if form.screenPortInvalid {
            Text("Enter a screen port from 1 to 65535. The default is 5900.")
                .foregroundStyle(.red)
        } else if form.sshPortInvalid {
            Text("Enter an SSH port from 1 to 65535. The default is 22.")
                .foregroundStyle(.red)
        } else {
            Text("Use an IP address, a hostname, or a Tailscale MagicDNS name.")
        }
    }

    private var authenticationFooter: String {
        var parts: [String] = []
        if removeStoredPassword && password.isEmpty {
            parts.append("Saving removes the main password.")
        }
        if removeSeparateSSH {
            parts.append("Saving removes the separate SSH password.")
        }
        if screenEnabled {
            parts.append(os == .mac
                ? "Use the Mac account's short name and password. Leave Username blank to use a VNC password."
                : "Leave Username blank to use a VNC password.")
        }
        if sshEnabled {
            parts.append(os.sshRequirement)
        }
        parts.append("Passwords are kept in the Keychain.")
        return parts.joined(separator: " ")
    }

    private var behaviorFooter: String {
        if allowsUnauthenticated {
            return "This computer may allow connections without authentication. Use only on a trusted network. Clipboard sync is disabled."
        }
        let observe = "Observe only watches the screen without sending any input."
        if observeOnly {
            return observe + " Nothing is copied while observing."
        }
        if clipboardSync {
            return observe + " Clipboard sync copies text both ways while connected. Text already on the clipboard is not sent on connect."
        }
        return observe + " Clipboard sync is off: nothing is copied automatically. Use Send Clipboard to Mac in the session menu."
    }

    private var header: some View {
        HStack {
            SheetCircleButton(kind: .close, accessibilityTitle: "Cancel") { dismiss() }
            Spacer()
            Text(isNew ? "New Computer" : "Edit Computer")
                .font(.headline)
                .lineLimit(1)
                .minimumScaleFactor(0.5)
                .accessibilityAddTraits(.isHeader)
            Spacer()
            SheetCircleButton(kind: .confirm, accessibilityTitle: "Save") { save() }
                .disabled(!form.canSave || !keyChoiceComplete)
        }
        .padding(.horizontal, 16)
        .padding(.top, 14)
        .padding(.bottom, 8)
        .background(Color(.systemGroupedBackground))
    }

    private var groupName: String {
        guard let groupID, let group = store.groups.first(where: { $0.id == groupID }) else { return "None" }
        return group.name
    }

    // MARK: Actions

    private func loadPasswordIfNeeded() {
        guard !didLoadPassword else { return }
        didLoadPassword = true
        guard !isNew else { return }
        do {
            let primary = try credentials.password(for: draft.id)
            hasSeparateSSHPassword = try credentials.password(for: draft.id, kind: .ssh) != nil
            if let stored = primary, !stored.isEmpty {
                loadedPassword = stored
                password = stored
                hasStoredPassword = true
            }
        } catch {
            errorMessage = "Could not read the saved password. Close and reopen this editor to try again."
        }
    }

    private func save(choice: ComputerLoginEdit.Choice? = nil) {
        let form = self.form
        guard form.canSave, keyChoiceComplete else { return }

        var screen = draft
        screen.name = trimmedName
        screen.setHost(host)
        // A port that is hidden (its switch off) keeps its last value for when it comes back.
        if screenEnabled, let port = form.screenPort { screen.port = port }
        if sshEnabled, let port = form.sshPort { screen.sshPort = port }
        screen.os = os
        screen.username = username.trimmingCharacters(in: .whitespacesAndNewlines)
        screen.groupID = groupID
        screen.controlMode = controlMode
        screen.observeOnly = observeOnly
        screen.allowsUnauthenticated = screenEnabled && allowsUnauthenticated
        screen.clipboardSync = clipboardSync && !screen.allowsUnauthenticated
        screen.screenEnabled = screenEnabled
        screen.sshEnabled = sshEnabled
        screen.sshUsername = sshUsername.trimmingCharacters(in: .whitespacesAndNewlines)
        // A hidden Terminal keeps its last choice for when it comes back.
        if sshEnabled {
            screen.sshIdentityKey = terminalSignIn == .key ? selectedKey?.publicKey : nil
        }
        if forgetHostKey || screen.sshPort != draft.sshPort { screen.sshHostKey = nil }
        if screen.port != draft.port { screen.knownAddresses = [] }

        let edit = ComputerLoginEdit(original: isNew ? screen : draft, updated: screen)
        do {
            if !isNew, choice == nil, try edit.needsReview(in: credentials) {
                reviewPasswords = true
                return
            }
            let replacement = !password.isEmpty && (password != loadedPassword || removeStoredPassword)
                ? password : nil
            try edit.apply(choice ?? .keep, replacement: replacement,
                           removePrimary: removeStoredPassword, removeSeparateSSH: removeSeparateSSH,
                           in: credentials) {
                store.upsert(screen)
            }
            dismiss()
        } catch CredentialChangeError.commitFailed {
            store.dismissSaveFailure()
            errorMessage = "Could not save the computer. Your edits are still here. Check available storage and try Save again."
        } catch CredentialChangeError.rollbackFailed {
            store.dismissSaveFailure()
            errorMessage = "Could not restore all saved passwords. Check both logins before reconnecting."
        } catch {
            errorMessage = "Could not update passwords in the Keychain. Your edits are still here. Unlock your device and try Save again."
        }
    }
}

extension ControlMode {
    /// Display label used by pickers in the app shell.
    var poltergeistLabel: String {
        switch self {
        case .touch: return "Touch"
        case .trackpad: return "Trackpad"
        }
    }
}
