import SwiftUI
import PoltergeistCore

/// Form sheet used both to create a new screen and to edit an existing one.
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
        NavigationStack {
            Form {
                Section {
                    TextField("Name", text: $name)
                    TextField("Host", text: $host)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    TextField("Port", text: $portText)
                        .keyboardType(.numberPad)
                    Picker("Operating System", selection: $os) {
                        ForEach(RemoteOS.allCases, id: \.self) { option in
                            Text(option.displayName).tag(option)
                        }
                    }
                } header: {
                    Text("Screen")
                } footer: {
                    if parsedPort == nil {
                        Text("Enter a port from 1 to 65535. The default is 5900.")
                            .foregroundStyle(.red)
                    } else {
                        Text("Use an IP address, a hostname, or a Tailscale MagicDNS name.")
                    }
                }

                Section {
                    TextField("Username", text: $username)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    SecureField("Password", text: $password)
                    if hasStoredPassword && !removeStoredPassword {
                        Button("Remove Saved Password", role: .destructive) {
                            removeStoredPassword = true
                            password = ""
                        }
                    }
                    if removeStoredPassword && password.isEmpty {
                        Text("The saved password will be removed when you save.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                } header: {
                    Text("Sign In")
                } footer: {
                    Text("Username is the Mac account short name. Leave it blank to sign in with the VNC password only. The password is stored in the Keychain.")
                }

                Section {
                    Picker("Group", selection: $groupID) {
                        Text("None").tag(UUID?.none)
                        ForEach(sortedGroups) { group in
                            Text(group.name).tag(Optional(group.id))
                        }
                    }
                    Picker("Control Mode", selection: $controlMode) {
                        ForEach(ControlMode.allCases, id: \.self) { mode in
                            Text(mode.poltergeistLabel).tag(mode)
                        }
                    }
                    Toggle("Observe Only", isOn: $observeOnly)
                } header: {
                    Text("Session")
                } footer: {
                    Text("Observe only watches the screen without sending any input.")
                }
            }
            .navigationTitle(isNew ? "New Screen" : "Edit Screen")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save() }
                        .disabled(!canSave)
                }
            }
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
        screen.host = trimmedHost
        screen.port = port
        screen.os = os
        screen.username = username.trimmingCharacters(in: .whitespacesAndNewlines)
        screen.groupID = groupID
        screen.controlMode = controlMode
        screen.observeOnly = observeOnly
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
