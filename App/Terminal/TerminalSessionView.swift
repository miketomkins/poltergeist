import SwiftUI
import UIKit
import PoltergeistCore

/// Full-screen terminal for one saved computer: header, the terminal itself, and the
/// connecting / trust / sign-in / ended states around it.
struct TerminalSessionView: View {
    private let credentials: CredentialStore
    private let onClose: () -> Void

    @State private var session: TerminalSession
    @State private var backgroundGrace = BackgroundGrace()
    @AppStorage("terminal.fontSize") private var fontSize: Double = 13
    @Environment(\.scenePhase) private var scenePhase

    init(screen: SavedScreen, credentials: CredentialStore,
         resolveLogin: @escaping (SavedScreen) -> TerminalLogin,
         onUpdate: @escaping (SavedScreen) -> Bool,
         onConnected: @escaping () -> Void,
         onClose: @escaping () -> Void) {
        self.credentials = credentials
        self.onClose = onClose
        let session = TerminalSession(screen: screen, credentials: credentials, resolveLogin: resolveLogin)
        session.onUpdate = onUpdate
        session.onConnected = onConnected
        _session = State(initialValue: session)
    }

    private var screen: SavedScreen { session.screen }

    var body: some View {
        VStack(spacing: 0) {
            header
            ZStack {
                TerminalHostView(session: session, fontSize: $fontSize)
                    .padding(.horizontal, 4)
                    .opacity(session.state == .idle ? 0 : 1)
                overlay
            }
        }
        .background(Color.black.ignoresSafeArea())
        .preferredColorScheme(.dark)
        .sheet(item: $session.credentialRequest) { request in
            CredentialPrompt(
                request: request,
                screenName: screen.name,
                host: screen.host,
                usernamePrompt: screen.os.usernamePrompt,
                onSubmit: { username, password, save in
                    session.submitCredentials(username: username, password: password, savePassword: save)
                },
                onCancel: { session.cancelCredentials() }
            )
        }
        .alert("Login Not Saved", isPresented: Binding(
            get: { session.loginSaveError != nil },
            set: { if !$0 { session.loginSaveError = nil } }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(session.loginSaveError ?? "")
        }
        .alert(trustTitle, isPresented: trustPresented, presenting: session.trustRequest) { _ in
            Button("Cancel", role: .cancel) { session.declineTrust() }
            Button("Trust") { session.trust() }
        } message: { request in
            Text("This is the first terminal connection to \(screen.name). Check that its key fingerprint matches before trusting it. No password is sent until you do.\n\n\(request.fingerprint)\n\(request.keyType)")
        }
        .alert(changedTitle, isPresented: changePresented, presenting: session.keyChange) { _ in
            Button("Close", role: .cancel) { session.dismissKeyChange() }
        } message: { change in
            Text("\(screen.name) answered with a different key (\(change.fingerprint)) than the one you trusted. Poltergeist did not send your password. If the \(screen.os.computerNoun) was reinstalled, use Forget Trusted Key in Edit Computer.")
        }
        .onAppear { if session.state == .idle { session.connect() } }
        .onDisappear { session.shutdown(); backgroundGrace.cancel() }
        .onChange(of: scenePhase) { _, phase in handleScenePhase(phase) }
    }

    // MARK: Pieces

    private var header: some View {
        HStack(spacing: 12) {
            SheetCircleButton(kind: .close, accessibilityTitle: "Close Terminal", action: close)
                .accessibilityIdentifier(AXID.Terminal.close)
            Spacer(minLength: 0)
            Text(screen.name)
                .font(.headline)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 0)
            Circle()
                .fill(session.isConnected ? Color.green : Color.gray)
                .frame(width: 10, height: 10)
                .frame(width: 32, height: 32)
                .accessibilityLabel(session.isConnected ? "Connected" : "Not connected")
                .accessibilityIdentifier(AXID.Terminal.status)
        }
        .padding(.horizontal, 16)
        .padding(.top, 8)
        .padding(.bottom, 8)
        .foregroundStyle(.white)
        // The header shares its row with the terminal's own text; keep it from crowding it out.
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
    }

    @ViewBuilder
    private var overlay: some View {
        switch session.state {
        case .idle, .connecting:
            if session.credentialRequest == nil {
                ConnectingOverlay(screenName: screen.name, status: "Connecting…", thumbnail: nil, onCancel: close)
            }
        case .connected:
            EmptyView()
        case .ended(let title, let message, let reconnectable):
            ended(title: title, message: message, reconnectable: reconnectable)
        }
    }

    private func ended(title: String, message: String, reconnectable: Bool) -> some View {
        VStack(spacing: 16) {
            Image(systemName: reconnectable ? "bolt.horizontal.circle" : "exclamationmark.shield")
                .font(.system(size: 40))
                .foregroundStyle(reconnectable ? Color.accentColor : .orange)
            Text(title)
                .font(.title3.weight(.semibold))
            Text(message)
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 420)
            HStack(spacing: 12) {
                Button("Close", action: close)
                    .buttonStyle(.bordered)
                    .accessibilityIdentifier(AXID.Session.endedClose)
                if reconnectable {
                    Button("Reconnect") { session.connect() }
                        .buttonStyle(.borderedProminent)
                        .accessibilityIdentifier(AXID.Terminal.reconnect)
                }
            }
            .padding(.top, 4)
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.black.opacity(0.85))
        .foregroundStyle(.white)
    }

    private var trustTitle: String {
        screen.os == .mac ? "Trust This Mac?" : "Trust This Computer?"
    }

    private var changedTitle: String {
        screen.os == .mac ? "This Mac's Key Changed" : "This Computer's Key Changed"
    }

    // Each button answers the request itself; SwiftUI may clear the binding first.
    private var trustPresented: Binding<Bool> {
        Binding(get: { session.trustRequest != nil }, set: { _ in })
    }

    private var changePresented: Binding<Bool> {
        Binding(get: { session.keyChange != nil }, set: { _ in })
    }

    // MARK: Lifecycle

    private func close() {
        backgroundGrace.cancel()
        session.shutdown()
        onClose()
    }

    private func handleScenePhase(_ phase: ScenePhase) {
        switch phase {
        case .background:
            guard session.state == .connected || session.state == .connecting else { return }
            backgroundGrace.beginAsync { [session] in
                await session.disconnect(message: "The terminal was closed because Poltergeist was in the background.")
            }
        case .active:
            backgroundGrace.cancel()
        default:
            break
        }
    }
}
