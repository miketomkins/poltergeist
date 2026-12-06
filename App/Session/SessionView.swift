import SwiftUI
import UIKit
import PoltergeistCore

/// The whole remote session UI: connecting, credential prompt, the remote screen with its
/// toolbar, and the failed state.
struct SessionView: View {
    private let screen: SavedScreen
    private let credentials: CredentialStore
    /// Where to keep this Mac's last frame; `nil` for screens that are not saved.
    private let thumbnails: ThumbnailStore?
    private let onClose: () -> Void
    /// Called each time the session reaches `.connected`, so the library records real connections only.
    private let onConnected: () -> Void
    /// Called with the host's addresses after a successful connection (saved screens only).
    private let onAddressesVerified: ([String]) -> Void

    @State private var session: RemoteSession?
    @State private var backgroundGrace = BackgroundGrace()
    @State private var savedIdleTimerDisabled: Bool?
    @State private var clipboardToastVisible = false
    @State private var clipboardToastTask: Task<Void, Never>?
    @State private var connectingThumbnail: UIImage?
    @State private var didCaptureThumbnail = false
    @AppStorage(SessionToolbarStyle.storageKey) private var toolbarStyleRaw = SessionToolbarStyle.floating.rawValue
    @Environment(\.scenePhase) private var scenePhase

    init(screen: SavedScreen, credentials: CredentialStore, thumbnails: ThumbnailStore?,
         onConnected: @escaping () -> Void = {},
         onAddressesVerified: @escaping ([String]) -> Void = { _ in },
         onClose: @escaping () -> Void) {
        self.screen = screen
        self.credentials = credentials
        self.thumbnails = thumbnails
        self.onConnected = onConnected
        self.onAddressesVerified = onAddressesVerified
        self.onClose = onClose
        // Read synchronously so the blurred last frame is there on the first frame.
        _connectingThumbnail = State(initialValue: thumbnails.flatMap {
            ThumbnailImages.load(for: screen.id, from: $0)
        })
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
        .alert(
            addressChangeTitle,
            isPresented: addressChangePresented,
            presenting: session?.addressChange
        ) { _ in
            Button("Cancel", role: .cancel) {
                session?.declineAddressChange()
            }
            Button("Send Password") {
                session?.confirmAddressChange()
            }
        } message: { request in
            Text(AddressTrust.changeMessage(screenName: screen.name,
                                            previous: request.previous,
                                            current: request.current,
                                            computer: computerNoun))
        }
        .onAppear(perform: start)
        .onDisappear(perform: stop)
        .onChange(of: scenePhase) { _, newPhase in
            handleScenePhase(newPhase)
        }
        .onChange(of: isConnected) { _, connected in
            updateIdleTimer(keepAwake: connected)
            if connected { onConnected() }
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
        ConnectingOverlay(
            screenName: screen.name,
            status: session.state.connectingStatus ?? "Connecting…",
            thumbnail: connectingThumbnail,
            onCancel: close
        )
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
                    .accessibilityIdentifier(AXID.Session.endedClose)
                Button("Retry", action: retry)
                    .buttonStyle(.borderedProminent)
                    .accessibilityIdentifier(AXID.Session.endedRetry)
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

    private var computerNoun: String {
        screen.os == .mac ? "Mac" : "computer"
    }

    private var addressChangeTitle: String {
        screen.os == .mac ? "This Mac's Address Changed" : "This Computer's Address Changed"
    }

    private var addressChangePresented: Binding<Bool> {
        Binding(
            get: { session?.addressChange != nil },
            // Each button answers the request itself. SwiftUI may clear the binding before it
            // runs the button's action, so the setter must not answer on its own.
            set: { _ in }
        )
    }

    // MARK: - Lifecycle

    private func start() {
        if session == nil {
            let newSession = RemoteSession(screen: screen, credentials: credentials)
            let report = onAddressesVerified
            newSession.onAddressesVerified = { addresses in report(addresses) }
            session = newSession
            newSession.connect()
        }
    }

    private func stop() {
        backgroundGrace.cancel()
        clipboardToastTask?.cancel()
        captureThumbnail()
        session?.shutdown()
        updateIdleTimer(keepAwake: false)
    }

    private func close() {
        stop()
        onClose()
    }

    /// Saves the last frame as this Mac's library thumbnail. Sessions that never drew a frame
    /// leave the previous thumbnail alone.
    private func captureThumbnail() {
        guard !didCaptureThumbnail, let thumbnails, let frame = session?.image else { return }
        didCaptureThumbnail = true
        ThumbnailImages.capture(frame, for: screen.id, into: thumbnails)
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
