import SwiftUI
import UIKit
import PoltergeistCore

/// The whole remote session UI: connecting, credential prompt, the remote screen with its
/// toolbar, and the failed state.
struct SessionView: View {
    private let screen: SavedScreen
    private let credentials: CredentialStore
    private let onClose: () -> Void

    @State private var session: RemoteSession?
    @State private var backgroundGrace = BackgroundGrace()
    @State private var savedIdleTimerDisabled: Bool?
    @State private var clipboardToastVisible = false
    @State private var clipboardToastTask: Task<Void, Never>?
    @AppStorage(SessionToolbarStyle.storageKey) private var toolbarStyleRaw = SessionToolbarStyle.floating.rawValue
    @Environment(\.scenePhase) private var scenePhase

    init(screen: SavedScreen, credentials: CredentialStore, onClose: @escaping () -> Void) {
        self.screen = screen
        self.credentials = credentials
        self.onClose = onClose
    }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if let session {
                content(for: session)
            }
        }
        .preferredColorScheme(.dark)
        .statusBarHidden(true)
        .persistentSystemOverlays(.hidden)
        .sheet(item: credentialBinding) { request in
            CredentialPrompt(
                request: request,
                screenName: screen.name,
                host: screen.host,
                onSubmit: { username, password, save in
                    session?.submitCredentials(username: username, password: password, savePassword: save)
                },
                onCancel: {
                    session?.cancelCredentials()
                }
            )
        }
        .onAppear(perform: start)
        .onDisappear(perform: stop)
        .onChange(of: scenePhase) { _, newPhase in
            handleScenePhase(newPhase)
        }
        .onChange(of: isConnected) { _, connected in
            updateIdleTimer(keepAwake: connected)
        }
        .onChange(of: session?.remoteClipboardEventCount ?? 0) { _, _ in
            showClipboardToast()
        }
    }

    // MARK: - States

    @ViewBuilder
    private func content(for session: RemoteSession) -> some View {
        switch session.state {
        case .connected:
            connectedView(session)
        case .failed(let message):
            endedView(title: "Connection Failed", message: message)
        case .disconnected:
            endedView(title: "Disconnected", message: "The session with \(screen.name) has ended.")
        case .idle, .connecting, .authenticating:
            connectingView(session)
        }
    }

    private var toolbarStyle: SessionToolbarStyle {
        SessionToolbarStyle(rawValue: toolbarStyleRaw) ?? .floating
    }

    private func connectedView(_ session: RemoteSession) -> some View {
        VStack(spacing: 0) {
            FramebufferView(session: session)
                .ignoresSafeArea(.container, edges: toolbarStyle == .floating ? .all : [.top, .horizontal])
            if toolbarStyle == .docked {
                SessionToolbar(session: session, onDisconnect: close, onFloat: {
                    toolbarStyleRaw = SessionToolbarStyle.floating.rawValue
                })
            }
        }
        .overlay {
            if toolbarStyle == .floating {
                RadialToolbar(session: session, onDisconnect: close, onDock: {
                    toolbarStyleRaw = SessionToolbarStyle.docked.rawValue
                })
            }
        }
        .overlay(alignment: .top) {
            if clipboardToastVisible {
                Label("Copied from \(screen.name)", systemImage: "doc.on.clipboard")
                    .font(.footnote.weight(.medium))
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .background(.ultraThinMaterial, in: Capsule())
                    .padding(.top, 12)
                    .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .animation(.easeInOut(duration: 0.2), value: clipboardToastVisible)
    }

    private func connectingView(_ session: RemoteSession) -> some View {
        VStack(spacing: 20) {
            ProgressView()
                .controlSize(.large)
                .tint(.white)
            VStack(spacing: 6) {
                Text(session.state == .authenticating ? "Signing in" : "Connecting")
                    .font(.headline)
                Text("\(screen.name) (\(screen.host))")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
            Button("Cancel", role: .cancel, action: close)
                .buttonStyle(.bordered)
        }
        .padding()
        .foregroundStyle(.white)
    }

    private func endedView(title: String, message: String) -> some View {
        VStack(spacing: 16) {
            Image(systemName: "exclamationmark.triangle")
                .font(.system(size: 40))
                .foregroundStyle(.yellow)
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
                Button("Retry", action: retry)
                    .buttonStyle(.borderedProminent)
            }
            .padding(.top, 4)
        }
        .padding(24)
        .foregroundStyle(.white)
    }

    // MARK: - Bindings

    private var isConnected: Bool {
        session?.state == .connected
    }

    private var credentialBinding: Binding<CredentialRequest?> {
        Binding(
            get: { session?.credentialRequest },
            set: { newValue in
                // The sheet only clears this when it is dismissed without an answer.
                if newValue == nil, session?.credentialRequest != nil {
                    session?.cancelCredentials()
                }
            }
        )
    }

    // MARK: - Lifecycle

    private func start() {
        if session == nil {
            let newSession = RemoteSession(screen: screen, credentials: credentials)
            session = newSession
            newSession.connect()
        }
    }

    private func stop() {
        backgroundGrace.cancel()
        clipboardToastTask?.cancel()
        session?.shutdown()
        updateIdleTimer(keepAwake: false)
    }

    private func close() {
        stop()
        onClose()
    }

    private func retry() {
        guard let session else { return }
        session.connect()
    }

    private func updateIdleTimer(keepAwake: Bool) {
        let application = UIApplication.shared
        if keepAwake {
            if savedIdleTimerDisabled == nil {
                savedIdleTimerDisabled = application.isIdleTimerDisabled
            }
            application.isIdleTimerDisabled = true
        } else if let saved = savedIdleTimerDisabled {
            application.isIdleTimerDisabled = saved
            savedIdleTimerDisabled = nil
        }
    }

    private func handleScenePhase(_ phase: ScenePhase) {
        guard let session else { return }
        switch phase {
        case .background:
            switch session.state {
            case .connecting, .authenticating, .connected:
                backgroundGrace.begin {
                    session.disconnect(message: "The session was closed because Poltergeist was in the background.")
                }
            case .idle, .failed, .disconnected:
                break
            }
        case .active:
            backgroundGrace.cancel()
        case .inactive:
            break
        @unknown default:
            break
        }
    }

    private func showClipboardToast() {
        guard session?.remoteClipboardText != nil else { return }
        clipboardToastTask?.cancel()
        clipboardToastVisible = true
        clipboardToastTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            guard !Task.isCancelled else { return }
            clipboardToastVisible = false
        }
    }
}

/// Keeps the connection alive for a short while after the app goes to the background, then
/// disconnects cleanly instead of letting the system drop the socket.
@MainActor
final class BackgroundGrace {
    private var taskID: UIBackgroundTaskIdentifier = .invalid
    private var timer: Task<Void, Never>?
    private var onExpire: (@MainActor () -> Void)?

    private static let graceNanoseconds: UInt64 = 25_000_000_000

    func begin(onExpire: @escaping @MainActor () -> Void) {
        cancel()
        self.onExpire = onExpire
        taskID = UIApplication.shared.beginBackgroundTask(withName: "Poltergeist session") { [weak self] in
            MainActor.assumeIsolated {
                self?.expire()
            }
        }
        timer = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: Self.graceNanoseconds)
            guard !Task.isCancelled else { return }
            self?.expire()
        }
    }

    func cancel() {
        timer?.cancel()
        timer = nil
        onExpire = nil
        endBackgroundTask()
    }

    private func expire() {
        let action = onExpire
        onExpire = nil
        timer?.cancel()
        timer = nil
        action?()
        endBackgroundTask()
    }

    private func endBackgroundTask() {
        guard taskID != .invalid else { return }
        UIApplication.shared.endBackgroundTask(taskID)
        taskID = .invalid
    }
}
