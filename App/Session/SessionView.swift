import SwiftUI
import UIKit
import PoltergeistCore

/// The whole remote session UI: connecting, credential prompt, the remote screen with its
/// toolbar, and the failed state.
struct SessionView: View {
    private let screen: SavedScreen
    private let credentials: CredentialStore
    private let canSavePassword: Bool
    /// Where to keep this Mac's last frame; `nil` for screens that are not saved.
    private let thumbnails: ThumbnailImages?
    private let onClose: () -> Void
    /// Called each time the session reaches `.connected`, so the library records real connections only.
    private let onConnected: () -> Void
    private let onDisplayPreference: (DisplayPreference) -> Void
    /// Called with the host's addresses after a successful connection (saved screens only).
    private let onAddressesVerified: ([String]) -> Void

    @MainActor private static var transportNotice = ScreenTransportNotice()
    @State private var needsNotice: Bool
    @State private var session: RemoteSession?
    @State private var backgroundGrace = BackgroundGrace()
    @State private var savedIdleTimerDisabled: Bool?
    @State private var clipboardToastVisible = false
    @State private var clipboardToastTask: Task<Void, Never>?
    @State private var connectingThumbnail: UIImage?
    @State private var thumbnailCapture: ThumbnailStore.Capture?
    /// Teardown scheduled by a disappear; cancelled if the view appears again (#40).
    @State private var pendingTeardown: Task<Void, Never>?
    /// Set by `close()`, which tears down at once, so the following disappear has nothing to do.
    @State private var isClosed = false
    @AppStorage(SessionToolbarStyle.storageKey) private var toolbarStyleRaw = SessionToolbarStyle.floating.rawValue
    @Environment(\.scenePhase) private var scenePhase

    /// How long a disappear waits before ending the session; the spurious disappear/appear
    /// pair during a sheet dismissal is a few milliseconds apart.
    private static let teardownDelayNanoseconds: UInt64 = 1_000_000_000

    init(screen: SavedScreen, credentials: CredentialStore, canSavePassword: Bool, thumbnails: ThumbnailImages?,
         onConnected: @escaping () -> Void = {},
         onDisplayPreference: @escaping (DisplayPreference) -> Void = { _ in },
         onAddressesVerified: @escaping ([String]) -> Void = { _ in },
         onClose: @escaping () -> Void) {
        self.screen = screen
        self.credentials = canSavePassword ? credentials : InMemoryCredentialStore()
        self.canSavePassword = canSavePassword
        _needsNotice = State(initialValue: Self.transportNotice.requiresNotice(for: screen, saved: canSavePassword))
        self.thumbnails = thumbnails
        self.onConnected = onConnected
        self.onDisplayPreference = onDisplayPreference
        self.onAddressesVerified = onAddressesVerified
        self.onClose = onClose
        _connectingThumbnail = State(initialValue: thumbnails?.image(for: screen.id))
    }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if let session {
                content(for: session)
            } else if needsNotice {
                transportWarning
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
                canSavePassword: canSavePassword,
                savedScreen: screen,
                onSubmit: { username, password, save in
                    session?.submitCredentials(username: username, password: password, savePassword: save)
                },
                onCancel: {
                    session?.cancelCredentials()
                }
            )
        }
        .alert("Password Not Saved", isPresented: Binding(
            get: { session?.passwordSaveFailed == true },
            set: { session?.passwordSaveFailed = $0 }
        )) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("The Keychain could not save your password. You can keep working. To retry, edit this computer in the library.")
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
        .onAppear(perform: appeared)
        .onDisappear(perform: disappeared)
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

    private var transportWarning: some View {
        ScrollView {
            VStack(spacing: 18) {
                Image(systemName: "lock.open").font(.largeTitle).foregroundStyle(.yellow)
                    .accessibilityHidden(true)
                Text("Use a trusted network").font(.title2.bold()).accessibilityAddTraits(.isHeader)
                Text(verbatim: screen.host).font(.headline)
                Text("Screen Sharing · Port \(String(screen.port))")
                Text("Poltergeist can’t verify this computer’s identity or encrypt the screen session. Use a trusted private network or VPN. If you’re unsure, cancel.")
                Button("Continue") {
                    guard !isClosed, needsNotice else { return }
                    needsNotice = false
                    Self.transportNotice.acknowledge(screen, saved: canSavePassword)
                    start()
                }
                .buttonStyle(.borderedProminent)
                .accessibilityIdentifier(AXID.Session.transportContinue)
                Button("Cancel", role: .cancel, action: close)
                    .accessibilityIdentifier(AXID.Session.transportCancel)
            }
            .multilineTextAlignment(.center)
            .frame(maxWidth: 440)
            .padding(24)
            .frame(maxWidth: .infinity)
        }
        .defaultScrollAnchor(.center)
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
        .safeAreaInset(edge: .top, spacing: 0) {
            if session.isUnauthenticated {
                Label("Unauthenticated", systemImage: "exclamationmark.triangle.fill")
                    .font(.footnote.bold())
                    .foregroundStyle(.black)
                    .padding(.vertical, 5)
                    .frame(maxWidth: .infinity)
                    .background(.yellow)
                    .accessibilityIdentifier("session.unauthenticated")
            }
        }
        .overlay(alignment: .top) {
            if clipboardToastVisible && session.canUseClipboard {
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

    private func appeared() {
        pendingTeardown?.cancel()
        pendingTeardown = nil
        guard !isClosed, !needsNotice else { return }
        start()
    }

    /// Opening a screen while a sheet above the library is still closing makes SwiftUI report
    /// a disappear and, a few milliseconds later, an appear for the same view (#40). Tearing
    /// the session down on that disappear left it showing "Disconnected", so the teardown
    /// waits briefly and an appear in between keeps the session. `close()` still stops at once.
    private func disappeared() {
        guard !isClosed else { return }
        pendingTeardown?.cancel()
        // Captured now: the view's state may no longer be readable once it is really gone.
        let teardown = makeTeardown()
        pendingTeardown = Task { @MainActor in
            try? await Task.sleep(nanoseconds: Self.teardownDelayNanoseconds)
            guard !Task.isCancelled else { return }
            teardown()
        }
    }

    private func start() {
        if session == nil {
            thumbnailCapture = thumbnails?.beginCapture(for: screen.id)
            let newSession = RemoteSession(screen: screen, credentials: credentials)
            newSession.onDisplayPreference = onDisplayPreference
            let report = onAddressesVerified
            newSession.onAddressesVerified = { addresses in report(addresses) }
            session = newSession
            newSession.connect()
        }
    }

    private func stop() {
        pendingTeardown?.cancel()
        pendingTeardown = nil
        let teardown = makeTeardown()
        thumbnailCapture = nil
        savedIdleTimerDisabled = nil
        teardown()
    }

    private func close() {
        isClosed = true
        stop()
        onClose()
    }

    /// Ends the session: cancels background grace and the clipboard toast, saves the last frame
    /// as this Mac's library thumbnail (sessions that never drew a frame leave the previous one
    /// alone), disconnects, and restores the idle timer. Everything it needs is captured when
    /// it is made, so it can run after the view is gone.
    private func makeTeardown() -> @MainActor () -> Void {
        let session = self.session
        let grace = backgroundGrace
        let toastTask = clipboardToastTask
        let thumbnails = self.thumbnails
        let capture = thumbnailCapture
        let savedIdleTimer = savedIdleTimerDisabled
        return {
            grace.cancel()
            toastTask?.cancel()
            if let thumbnails, let capture, let frame = session?.previewImage {
                thumbnails.capture(frame, for: capture)
            }
            session?.shutdown()
            if let savedIdleTimer {
                UIApplication.shared.isIdleTimerDisabled = savedIdleTimer
            }
        }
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
            session.onBeforeNonPointerInput?()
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
            session.onBeforeNonPointerInput?()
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
        asyncExpire = nil
        endBackgroundTask()
    }

    private var asyncExpire: (@MainActor () async -> Void)?

    /// Like `begin`, but keeps the background task alive until `onExpire` finishes, so a
    /// clean network close actually goes out before the app is suspended.
    func beginAsync(onExpire: @escaping @MainActor () async -> Void) {
        begin { [weak self] in
            guard let self else { return }
            // `expire` ends the background task right after this returns; take it over.
            let taskID = self.taskID
            self.taskID = .invalid
            Task { @MainActor in
                await onExpire()
                if taskID != .invalid {
                    UIApplication.shared.endBackgroundTask(taskID)
                }
            }
        }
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
