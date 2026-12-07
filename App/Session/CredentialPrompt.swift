import SwiftUI

/// Sheet asking for the credentials the remote computer wants. Apple Screen Sharing asks
/// for a user name and password; plain VNC servers ask for a password only.
struct CredentialPrompt: View {
    let request: CredentialRequest
    let screenName: String
    let host: String
    var usernamePrompt: String = "Mac Short Name"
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
         usernamePrompt: String = "Mac Short Name",
         onSubmit: @escaping (_ username: String, _ password: String, _ savePassword: Bool) -> Void,
         onCancel: @escaping () -> Void) {
        self.request = request
        self.screenName = screenName
        self.host = host
        self.usernamePrompt = usernamePrompt
        self.onSubmit = onSubmit
        self.onCancel = onCancel
        _username = State(initialValue: request.suggestedUsername)
    }

    private var canSubmit: Bool {
        !password.isEmpty && (!request.requiresUsername || !username.trimmingCharacters(in: .whitespaces).isEmpty)
    }

    var body: some View {
        IconRowPage {
            IconRowGroup("Authentication") {
                if request.requiresUsername {
                    IconTextFieldRow(title: "Username", systemImage: "person",
                                     prompt: usernamePrompt, text: $username)
                        .textContentType(.username)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .focused($focusedField, equals: .username)
                        .submitLabel(.next)
                        .onSubmit { focusedField = .password }
                    RowDivider()
                }
                IconTextFieldRow(title: "Password", systemImage: "key",
                                 prompt: "Required", text: $password, isSecure: true)
                    .textContentType(.password)
                    .focused($focusedField, equals: .password)
                    .submitLabel(.go)
                    .onSubmit(submit)
            } footer: {
                if let error = request.errorMessage {
                    Text(error)
                        .foregroundStyle(.red)
                } else {
                    Text(request.requiresUsername
                         ? "Sign in with a user account on \(host)."
                         : "Enter the screen sharing password for \(host).")
                }
            }

            IconRowGroup {
                IconToggleRow(title: "Save Password", systemImage: "lock", isOn: $savePassword)
            } footer: {
                Text("Saved passwords are kept in the Keychain on this device.")
            }
        }
        .safeAreaInset(edge: .top, spacing: 0) {
            HStack {
                SheetCircleButton(kind: .close, accessibilityTitle: "Cancel", action: onCancel)
                Spacer()
                Text(screenName)
                    .font(.headline)
                    .lineLimit(1)
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                SheetCircleButton(kind: .confirm, accessibilityTitle: "Connect", action: submit)
                    .disabled(!canSubmit)
            }
            .padding(.horizontal, 16)
            .padding(.top, 14)
            .padding(.bottom, 8)
            .background(Color(.systemGroupedBackground))
        }
        .onAppear {
            if request.requiresUsername && username.isEmpty {
                focusedField = .username
            } else {
                focusedField = .password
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