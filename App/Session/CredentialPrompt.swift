import SwiftUI

/// Sheet asking for the credentials the remote computer wants. Apple Screen Sharing asks
/// for a user name and password; plain VNC servers ask for a password only.
struct CredentialPrompt: View {
    let request: CredentialRequest
    let screenName: String
    let host: String
    let onSubmit: (_ username: String, _ password: String, _ savePassword: Bool) -> Void
    let onCancel: () -> Void

    @State private var username: String
    @State private var password: String = ""
    @State private var savePassword: Bool = true
    @FocusState private var focusedField: Field?

    private enum Field: Hashable {
        case username
        case password
    }

    init(request: CredentialRequest,
         screenName: String,
         host: String,
         onSubmit: @escaping (_ username: String, _ password: String, _ savePassword: Bool) -> Void,
         onCancel: @escaping () -> Void) {
        self.request = request
        self.screenName = screenName
        self.host = host
        self.onSubmit = onSubmit
        self.onCancel = onCancel
        _username = State(initialValue: request.suggestedUsername)
    }

    private var canSubmit: Bool {
        !password.isEmpty && (!request.requiresUsername || !username.trimmingCharacters(in: .whitespaces).isEmpty)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    if request.requiresUsername {
                        TextField("User name", text: $username)
                            .textContentType(.username)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .focused($focusedField, equals: .username)
                            .submitLabel(.next)
                            .onSubmit { focusedField = .password }
                    }
                    SecureField("Password", text: $password)
                        .textContentType(.password)
                        .focused($focusedField, equals: .password)
                        .submitLabel(.go)
                        .onSubmit(submit)
                } header: {
                    Text(request.requiresUsername
                         ? "Sign in with a user account on \(host)."
                         : "Enter the screen sharing password for \(host).")
                        .textCase(nil)
                } footer: {
                    if let error = request.errorMessage {
                        Text(error)
                            .foregroundStyle(.red)
                    }
                }

                Section {
                    Toggle("Save password", isOn: $savePassword)
                } footer: {
                    Text("Saved passwords are kept in the Keychain on this device.")
                }
            }
            .navigationTitle(screenName)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", action: onCancel)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Connect", action: submit)
                        .disabled(!canSubmit)
                }
            }
            .onAppear {
                if request.requiresUsername && username.isEmpty {
                    focusedField = .username
                } else {
                    focusedField = .password
                }
            }
        }
        .interactiveDismissDisabled()
    }

    private func submit() {
        guard canSubmit else { return }
        let name = username.trimmingCharacters(in: .whitespaces)
        onSubmit(name, password, savePassword)
    }
}
