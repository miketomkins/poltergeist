import SwiftUI
import PoltergeistCore

/// Sheet used both to create a new screen and to edit an existing one, built from the shared
/// icon rows in `App/Shared/IconRows.swift`.
@MainActor
struct ConnectionEditorView: View {
    let store: LibraryStore
    let credentials: CredentialStore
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

    @State private var didLoadPassword = false
    @State private var loadedPassword = ""
    @State private var hasStoredPassword = false
    @State private var removeStoredPassword = false
    @State private var errorMessage: String?

    init(store: LibraryStore, credentials: CredentialStore, draft: SavedScreen, isNew: Bool) {
        self.store = store
        self.credentials = credentials
        self.draft = draft
        self.isNew = isNew
        _name = State(initialValue: draft.name)
        _host = State(initialValue: draft.host)
        _portText = State(initialValue: String(draft.port))
        _os = State(initialValue: draft.os)
        _username = State(initialValue: draft.username)
        _groupID = State(initialValue: draft.groupID)
        _controlMode = State(initialValue: draft.controlMode)
        _observeOnly = State(initialValue: draft.observeOnly)
        _clipboardSync = State(initialValue: draft.clipboardSync)
    }

    // MARK: Validation

    private var trimmedName: String {
        name.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var trimmedHost: String {
        host.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var parsedPort: Int? {
        let text = portText.trimmingCharacters(in: .whitespaces)
        guard let value = Int(text), (1...65535).contains(value) else { return nil }
        return value
    }

    private var canSave: Bool {
        !trimmedName.isEmpty && !trimmedHost.isEmpty && parsedPort != nil
    }

    private var sortedGroups: [ScreenGroup] {
        store.groups.sorted {
            if $0.sortIndex != $1.sortIndex { return $0.sortIndex < $1.sortIndex }
            return $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
        }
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

            IconRowGroup("Connection") {
                IconTextFieldRow(title: "Host", systemImage: "network",
                                 prompt: "IP Address or Hostname", text: $host)
                    .keyboardType(.URL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                RowDivider()
                IconTextFieldRow(title: "Port", systemImage: "number", prompt: "5900", text: $portText)
                    .keyboardType(.numberPad)
            } footer: {
                if parsedPort == nil {
                    Text("Enter a port from 1 to 65535. The default is 5900.")
                        .foregroundStyle(.red)
                } else {
                    Text("Use an IP address, a hostname, or a Tailscale MagicDNS name.")
                }
            }

            IconRowGroup("Authentication") {
                IconTextFieldRow(title: "Username", systemImage: "person",
                                 prompt: "Mac Short Name", text: $username)
                    .textContentType(.username)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                RowDivider()
                IconTextFieldRow(title: "Password", systemImage: "key",
                                 prompt: "Ask if Required", text: $password, isSecure: true)
                if hasStoredPassword && !removeStoredPassword {
                    RowDivider()
                    ActionRow(title: "Remove Saved Password", role: .destructive) {
                        removeStoredPassword = true
                        password = ""
                    }
                }
            } footer: {
                if removeStoredPassword && password.isEmpty {
                    Text("The saved password will be removed when you save.")
                } else {
                    Text("Use the Mac account's short name and password. Leave Username blank to use a VNC password. Passwords are kept in the Keychain.")
                }
            }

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
                    .disabled(observeOnly)
            } footer: {
                Text(behaviorFooter)
            }
        }
        .safeAreaInset(edge: .top, spacing: 0) { header }
        .onAppear { loadPasswordIfNeeded() }
        .alert(
            "Could Not Save",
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

    private var behaviorFooter: String {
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
            Text(isNew ? "New Screen" : "Edit Screen")
                .font(.headline)
                .accessibilityAddTraits(.isHeader)
            Spacer()
            SheetCircleButton(kind: .confirm, accessibilityTitle: "Save") { save() }
                .disabled(!canSave)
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
        if let stored = try? credentials.password(for: draft.id), !stored.isEmpty {
            loadedPassword = stored
            password = stored
            hasStoredPassword = true
        }
    }

    private func save() {
        guard let port = parsedPort, canSave else { return }

        do {
            if !password.isEmpty {
                if password != loadedPassword {
                    try credentials.setPassword(password, for: draft.id)
                }
            } else if removeStoredPassword {
                try credentials.setPassword(nil, for: draft.id)
            }
        } catch {
            errorMessage = "The password could not be saved to the Keychain. \(error.localizedDescription)"
            return
        }

        var screen = draft
        screen.name = trimmedName
        if trimmedHost.caseInsensitiveCompare(draft.host.trimmingCharacters(in: .whitespacesAndNewlines)) != .orderedSame {
            // A host the user typed in themselves is a new trust decision, not a moved Mac.
            screen.knownAddresses = []
        }
        screen.host = trimmedHost
        screen.port = port
        screen.os = os
        screen.username = username.trimmingCharacters(in: .whitespacesAndNewlines)
        screen.groupID = groupID
        screen.controlMode = controlMode
        screen.observeOnly = observeOnly
        screen.clipboardSync = clipboardSync
        store.upsert(screen)
        dismiss()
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