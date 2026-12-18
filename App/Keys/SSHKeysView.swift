import SwiftUI
import UniformTypeIdentifiers
import PoltergeistCore
import PoltergeistSSH

/// Saved SSH keys: import from Files, inspect, share the public half, rename and delete.
/// Private keys live only in this device's Keychain (`SSHKeyMaterialStore`); the library
/// holds names and public keys.
@MainActor
struct SSHKeysView: View {
    let store: LibraryStore
    let keys: SSHKeyMaterialStore

    @Environment(\.dismiss) private var dismiss
    @State private var path: [UUID] = []
    @State private var importing = false
    @State private var importDraft: SSHKeyImportDraft?
    @State private var fileError: String?

    var body: some View {
        NavigationStack(path: $path) {
            Group {
                if store.sshKeys.isEmpty {
                    EmptyStateView(systemImage: "key.horizontal",
                                   title: "No SSH Keys",
                                   message: "Import a key from Files to sign in to computers that only accept keys.",
                                   actionTitle: "Import from Files",
                                   action: { importing = true })
                        .background(Color(.systemGroupedBackground).ignoresSafeArea())
                } else {
                    list
                }
            }
            .toolbar(.hidden, for: .navigationBar)
            .safeAreaInset(edge: .top, spacing: 0) { header }
            .navigationDestination(for: UUID.self) { id in
                SSHKeyDetailView(store: store, keys: keys, keyID: id)
            }
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.data, .text, .item]) { result in
            openPicked(result)
        }
        .sheet(item: $importDraft) { draft in
            SSHKeyImportView(store: store, keys: keys, draft: draft) { record in
                path = [record.id]
            }
        }
        .alert("Can't Import This File", isPresented: Binding(
            get: { fileError != nil }, set: { if !$0 { fileError = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(fileError ?? "")
        }
    }

    private var header: some View {
        HStack {
            SheetCircleButton(kind: .close, accessibilityTitle: "Close") { dismiss() }
            Spacer()
            Text("SSH Keys").font(.headline)
            Spacer()
            Button { importing = true } label: {
                Image(systemName: "plus")
                    .font(.body.weight(.semibold))
                    .frame(width: 32, height: 32)
                    .background(Color(.tertiarySystemFill), in: Circle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(Color.accentColor)
            .accessibilityLabel("Import from Files")
            .accessibilityIdentifier(AXID.Keys.importFile)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(Color(.systemGroupedBackground))
    }

    private var list: some View {
        IconRowPage {
            IconRowGroup("Keys") {
                ForEach(Array(sortedKeys.enumerated()), id: \.element.id) { index, record in
                    if index > 0 { RowDivider() }
                    NavigationLink(value: record.id) {
                        IconRow(record.name, systemImage: "key.horizontal") {
                            HStack(spacing: 6) {
                                Text(record.displayType).foregroundStyle(.secondary)
                                Image(systemName: "chevron.right")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.tertiary)
                                    .accessibilityHidden(true)
                            }
                        }
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("\(record.name), \(record.displayType)")
                    .accessibilityIdentifier(AXID.Keys.key(record.name))
                }
            } footer: {
                Text("Keys stay in this iPhone's Keychain. They aren't synced or included in backups.")
            }
        }
    }

    private var sortedKeys: [SSHKeyRecord] {
        store.sshKeys.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    private func openPicked(_ result: Result<URL, Error>) {
        guard case .success(let url) = result else { return } // Cancelled or unavailable.
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        do {
            importDraft = try SSHKeyImportDraft(fileURL: url)
        } catch let error as SSHKeyFileProblem {
            fileError = error.message
        } catch {
            fileError = SSHKeyFileProblem.unreadable.message
        }
    }
}

// MARK: - Import

/// A picked key file, held only until the import finishes or is cancelled.
struct SSHKeyImportDraft: Identifiable {
    let id = UUID()
    let fileName: String
    let keyType: String
    let isEncrypted: Bool
    let text: String

    /// Private key files are a few hundred bytes; anything far larger isn't one.
    static let maximumSize = 64 * 1024

    init(fileURL: URL) throws {
        let data = try Data(contentsOf: fileURL)
        guard data.count <= Self.maximumSize, let text = String(data: data, encoding: .utf8) else {
            throw SSHKeyFileProblem.notAKey
        }
        let info: (keyType: String, isEncrypted: Bool)
        do { info = try SSHPrivateKey.inspect(openSSH: text) } catch { throw SSHKeyFileProblem.notAKey }
        guard info.keyType == "ssh-ed25519" else { throw SSHKeyFileProblem.unsupported(info.keyType) }
        self.fileName = fileURL.lastPathComponent
        self.keyType = info.keyType
        self.isEncrypted = info.isEncrypted
        self.text = text
    }

    var suggestedName: String {
        let base = (fileName as NSString).deletingPathExtension
        return base.hasPrefix("id_") || base.isEmpty ? "Imported Key" : base
    }
}

enum SSHKeyFileProblem: Error {
    case unreadable
    case notAKey
    case unsupported(String)

    var message: String {
        switch self {
        case .unreadable:
            return "The file couldn't be opened. Try picking it again."
        case .notAKey:
            return "This isn't an OpenSSH private key. Pick the file without .pub, such as id_ed25519."
        case .unsupported(let type):
            let label: String
            switch type {
            case "ssh-rsa": label = "RSA"
            case let ecdsa where ecdsa.hasPrefix("ecdsa-"): label = "ECDSA"
            default: label = type
            }
            return "\(label) keys aren't supported yet. Use an Ed25519 key."
        }
    }
}

@MainActor
struct SSHKeyImportView: View {
    let store: LibraryStore
    let keys: SSHKeyMaterialStore
    let draft: SSHKeyImportDraft
    let onImported: (SSHKeyRecord) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var name: String
    @State private var passphrase = ""
    @State private var errorMessage: String?
    @State private var working = false

    init(store: LibraryStore, keys: SSHKeyMaterialStore, draft: SSHKeyImportDraft,
         onImported: @escaping (SSHKeyRecord) -> Void) {
        self.store = store
        self.keys = keys
        self.draft = draft
        self.onImported = onImported
        _name = State(initialValue: draft.suggestedName)
    }

    private var canImport: Bool {
        !working && !name.trimmingCharacters(in: .whitespaces).isEmpty
            && (!draft.isEncrypted || !passphrase.isEmpty)
    }

    var body: some View {
        IconRowPage {
            IconRowGroup("File") {
                IconRow(draft.fileName, systemImage: "doc") {
                    Text("ED25519").foregroundStyle(.secondary)
                }
            }
            IconRowGroup("Details") {
                IconTextFieldRow(title: "Name", systemImage: "textformat", prompt: "Required", text: $name)
                    .textInputAutocapitalization(.words)
                if draft.isEncrypted {
                    RowDivider()
                    IconTextFieldRow(title: "Passphrase", systemImage: "lock", prompt: "Required",
                                     text: $passphrase, isSecure: true)
                        .textContentType(.password)
                        .onSubmit { if canImport { importKey() } }
                }
            } footer: {
                VStack(alignment: .leading, spacing: 8) {
                    if let errorMessage {
                        Text(errorMessage)
                            .foregroundStyle(.red)
                            .accessibilityIdentifier(AXID.Keys.importError)
                    }
                    Text(draft.isEncrypted
                         ? "The passphrase is used once to unlock the file and isn't saved. The key stays in this iPhone's Keychain and isn't synced or backed up."
                         : "The key stays in this iPhone's Keychain and isn't synced or backed up.")
                }
            }
        }
        .safeAreaInset(edge: .top, spacing: 0) { header }
        .interactiveDismissDisabled(working)
    }

    private var header: some View {
        HStack {
            SheetCircleButton(kind: .close, accessibilityTitle: "Cancel") { dismiss() }
            Spacer()
            Text("Import Key").font(.headline)
            Spacer()
            if working {
                ProgressView().frame(width: 32, height: 32)
            } else {
                SheetCircleButton(kind: .confirm, accessibilityTitle: "Import") { importKey() }
                    .disabled(!canImport)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(Color(.systemGroupedBackground))
    }

    private func importKey() {
        guard canImport else { return }
        working = true
        errorMessage = nil
        let text = draft.text
        let secret = draft.isEncrypted ? passphrase : nil
        Task {
            // Decrypting runs bcrypt, which takes a moment; keep it off the main thread.
            let parsed = await Task.detached(priority: .userInitiated) {
                Result { try SSHPrivateKey(openSSH: text, passphrase: secret) }
            }.value
            working = false
            switch parsed {
            case .failure(let error):
                errorMessage = Self.message(for: error)
            case .success(let key):
                do {
                    let record = try store.importSSHKey(name: name, publicKey: key.publicKey,
                                                        material: key.rawRepresentation,
                                                        origin: .imported, into: keys)
                    passphrase = ""
                    onImported(record)
                    dismiss()
                } catch {
                    errorMessage = Self.message(for: error)
                }
            }
        }
    }

    static func message(for error: Error) -> String {
        switch error {
        case SSHKeyError.wrongPassphrase:
            return "That passphrase didn't unlock the key. Try again."
        case SSHKeyError.passphraseRequired:
            return "Enter the key's passphrase."
        case SSHKeyError.unsupportedType:
            return "Only Ed25519 keys are supported."
        case SSHKeyImportError.duplicate(let existing):
            return "This key is already saved as \u{201C}\(existing)\u{201D}."
        case SSHKeyImportError.emptyName:
            return "Enter a name for the key."
        case SSHKeyImportError.keychainFailed:
            return "The key couldn't be saved to the Keychain. Unlock your iPhone and try again."
        case SSHKeyImportError.librarySaveFailed:
            return "The key couldn't be saved. Check available storage and try again."
        default:
            return "This file couldn't be read as an SSH key."
        }
    }
}

// MARK: - Detail

@MainActor
struct SSHKeyDetailView: View {
    let store: LibraryStore
    let keys: SSHKeyMaterialStore
    let keyID: UUID

    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var confirmDelete = false
    @State private var errorMessage: String?

    private var record: SSHKeyRecord? { store.sshKeys.first { $0.id == keyID } }

    var body: some View {
        Group {
            if let record {
                content(record)
            } else {
                EmptyStateView(systemImage: "key.horizontal", title: "Key Removed",
                               message: "This key is no longer saved on this iPhone.")
            }
        }
        .navigationTitle(record?.name ?? "Key")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
        .onAppear { name = record?.name ?? "" }
        .onDisappear(perform: commitName)
    }

    private func content(_ record: SSHKeyRecord) -> some View {
        IconRowPage {
            IconRowGroup("Details") {
                IconTextFieldRow(title: "Name", systemImage: "textformat", prompt: "Required", text: $name)
                    .onSubmit(commitName)
                RowDivider()
                IconRow("Type", systemImage: "key.horizontal") {
                    Text(record.displayType).foregroundStyle(.secondary)
                }
                RowDivider()
                VStack(alignment: .leading, spacing: 6) {
                    Label("Fingerprint", systemImage: "number")
                        .labelStyle(.titleOnly)
                    Text(record.fingerprint)
                        .font(.footnote.monospaced())
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier(AXID.Keys.fingerprint)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .accessibilityElement(children: .combine)
            } footer: {
                if let errorMessage {
                    Text(errorMessage).foregroundStyle(.red)
                }
            }

            IconRowGroup("Public Key") {
                Text(record.publicKey)
                    .font(.footnote.monospaced())
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                RowDivider()
                ShareLink(item: shareText(record)) {
                    Text("Share Public Key\u{2026}")
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 12)
                        .frame(minHeight: 46)
                        .contentShape(Rectangle())
                }
                .foregroundStyle(Color.accentColor)
                .accessibilityIdentifier(AXID.Keys.sharePublicKey)
            } footer: {
                Text("Add it to ~/.ssh/authorized_keys on the computer. Only the public key is shared; the private key never leaves this iPhone.")
            }

            let users = store.computers(using: record)
            IconRowGroup("Used By") {
                if users.isEmpty {
                    Text("No computers yet. Choose this key in Edit Computer \u{203A} Terminal Sign-In.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 12)
                } else {
                    ForEach(Array(users.enumerated()), id: \.element.id) { index, screen in
                        if index > 0 { RowDivider() }
                        IconRow(screen.name, systemImage: "apple.terminal") { EmptyView() }
                            .accessibilityElement(children: .combine)
                            .accessibilityLabel(screen.name)
                    }
                }
                RowDivider()
                ActionRow(title: "Delete Key\u{2026}", role: .destructive) { confirmDelete = true }
            }
            .accessibilityIdentifier(AXID.Keys.usedBy)
        }
        .confirmationDialog("Delete \u{201C}\(record.name)\u{201D}?", isPresented: $confirmDelete,
                            titleVisibility: .visible) {
            Button("Delete Key", role: .destructive) { delete(record) }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(deleteMessage(for: record))
        }
    }

    private func deleteMessage(for record: SSHKeyRecord) -> String {
        let base = "The private key is removed from this device. To use it again, import the file again."
        let names = store.computers(using: record).map(\.name)
        guard !names.isEmpty else { return base }
        let list = ListFormatter.localizedString(byJoining: names)
        return "\(list) sign\(names.count == 1 ? "s" : "") in with this key. Terminal won't connect to \(names.count == 1 ? "it" : "them") until you import the key again or choose another sign-in in Edit Computer. " + base
    }

    /// Public key line plus the key's name as the comment. Never includes private material.
    private func shareText(_ record: SSHKeyRecord) -> String {
        let comment = record.name.replacingOccurrences(of: "\n", with: " ")
        return "\(record.publicKey) \(comment)"
    }

    private func commitName() {
        guard let record, name != record.name else { return }
        if !store.renameSSHKey(id: record.id, to: name) {
            name = record.name
            store.dismissSaveFailure()
            errorMessage = "The new name couldn't be saved."
        }
    }

    private func delete(_ record: SSHKeyRecord) {
        do {
            try store.deleteSSHKey(id: record.id, from: keys)
            dismiss()
        } catch {
            errorMessage = "The key couldn't be deleted. Check available storage and try again."
        }
    }
}
