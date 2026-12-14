import Foundation
import CoreGraphics
import UIKit
import Observation
import PoltergeistCore
import RoyalVNCKit

/// Mouse buttons understood by `RemoteSession`. Kept separate from the engine's own
/// type so nothing outside this folder needs to import RoyalVNCKit.
enum PointerButton: Sendable {
    case left
    case middle
    case right
}

/// A request for the user to type credentials, shown by `CredentialPrompt`.
struct CredentialRequest: Identifiable, Equatable {
    let id = UUID()
    let requiresUsername: Bool
    let suggestedUsername: String
    let errorMessage: String?
}

/// Asks the user before the saved password goes to a host whose address changed (#29).
struct AddressChangeRequest: Identifiable, Equatable {
    let id = UUID()
    let previous: [String]
    /// Nil when the host's current address couldn't be looked up.
    let current: [String]?
}

/// Wraps one RoyalVNCKit connection (and its reconnect attempts) for a saved screen.
/// Every engine callback is hopped onto the main actor before it touches this object.
@MainActor
@Observable
final class RemoteSession {
    enum State: Equatable {
        case idle
        case connecting
        case authenticating
        case connected
        case failed(String)
        case disconnected
    }

    // MARK: Observed state

    let screen: SavedScreen
    private(set) var state: State = .idle
    /// Framebuffer size in remote pixels; zero until the server has sent it.
    private(set) var framebufferSize: CGSize = .zero
    /// Last pointer position sent to the server, in framebuffer pixels.
    private(set) var cursorPosition: CGPoint = .zero
    /// Pending credential prompt, if the engine is waiting for the user.
    private(set) var credentialRequest: CredentialRequest?
    var passwordSaveFailed = false
    /// Pending "address changed" question; the saved password is held back until answered.
    private(set) var addressChange: AddressChangeRequest?
    /// Most recent clipboard text received from the remote computer.
    private(set) var remoteClipboardText: String?
    /// Increments every time remote clipboard text arrives, so views can react to repeats.
    private(set) var remoteClipboardEventCount = 0
    /// Latest scaling the user picked; `id` increments so repeats re-apply after a pinch.
    private(set) var scalingRequest = ScalingRequest(scaling: .fit, id: 0)

    private(set) var displayLayout = DisplayLayout(framebufferSize: .zero)
    private(set) var displayPreference: DisplayPreference
    private(set) var displayRegion = CGRect.zero
    var adaptiveResolution = false
    var limitUpdatesToDisplay = true {
        didSet {
            guard oldValue != limitUpdatesToDisplay else { return }
            applyDisplay(cursor: cursorPosition, force: true)
        }
    }
    @ObservationIgnored var onDisplayPreference: ((DisplayPreference) -> Void)?
    @ObservationIgnored private var reportedDisplays: [DisplayRegion] = []
    @ObservationIgnored private weak var currentFramebuffer: VNCFramebuffer?

    var selectedDisplay: DisplaySelection { displayLayout.resolvedSelection(displayPreference.selection) }
    var followsCursor: Bool { selectedDisplay == .followCursor }

    var previewImage: CGImage? {
        guard let image, !displayRegion.isEmpty else { return nil }
        return displayRegion == displayLayout.bounds ? image : image.cropping(to: displayRegion)
    }

    func selectDisplay(_ selection: DisplaySelection) {
        displayPreference.selection = displayLayout.resolvedSelection(selection)
        applyDisplay(cursor: cursorPosition)
        onDisplayPreference?(displayPreference)
    }

    func setDisplayFallback(_ fallback: DisplayFallback) {
        displayPreference = DisplayPreference(fallback: fallback)
        rebuildLayout()
        selectDisplay(.all)
    }

    private func rebuildLayout() {
        displayLayout = DisplayLayout(framebufferSize: framebufferSize, reported: reportedDisplays,
                                      fallback: displayPreference.fallback)
    }

    func followCursor(at point: CGPoint) {
        guard followsCursor else { return }
        applyDisplay(cursor: point)
    }

    private func applyDisplay(cursor: CGPoint, force: Bool = false) {
        let next = displayLayout.visibleRect(for: selectedDisplay, cursor: cursor, previous: displayRegion)
        guard force || next != displayRegion else { return }
        displayRegion = next
        guard state == .connected, !next.isEmpty else { return }
        // A region of interest never changes the server desktop or its physical displays.
        let region = (!limitUpdatesToDisplay || next == displayLayout.bounds) ? nil : VNCRegion(
            x: UInt16(next.minX), y: UInt16(next.minY),
            width: UInt16(next.width), height: UInt16(next.height))
        connection?.setFramebufferUpdateRegion(region)
    }

    var modifiers = ModifierState()
    var controlMode: ControlMode
    var isKeyboardVisible = false

    /// True while no input is sent. Starts from the saved setting. A session opened for control
    /// can switch to observing and back; one opened observe-only cannot take control, because
    /// the engine was started without input.
    var isObserveOnly: Bool {
        willSet {
            if newValue && !isObserveOnly {
                connection?.setClipboardRedirectionPaused(true)
                onControlEnding?()
            }
        }
        didSet {
            if screen.observeOnly && !isObserveOnly {
                isObserveOnly = true
                return
            }
            if isObserveOnly {
                remoteClipboardText = nil
                modifiers = ModifierState()
                isKeyboardVisible = false
            } else if !screen.observeOnly {
                connection?.setClipboardRedirectionPaused(false)
            }
        }
    }

    @ObservationIgnored var onBeforeNonPointerInput: (@MainActor () -> Void)?
    @ObservationIgnored var onControlEnding: (@MainActor () -> Void)?
    private(set) var isUnauthenticated = false
    var canUseClipboard: Bool { canSendInput && !screen.allowsUnauthenticated && !isUnauthenticated }

    var canTakeControl: Bool { !screen.observeOnly }

    // MARK: Unobserved, high frequency state for the framebuffer view

    /// Current framebuffer image. Not observed: read it from `onFramebufferUpdate`.
    @ObservationIgnored private(set) var image: CGImage?
    /// Remote cursor image and hotspot (in cursor pixels). Nil when the server hides the cursor
    /// or never sends one.
    @ObservationIgnored private(set) var cursorImage: CGImage?
    @ObservationIgnored private(set) var cursorHotspot: CGPoint = .zero
    /// Region-updated signal. Called on the main actor with the dirty rect in framebuffer pixels.
    @ObservationIgnored var onFramebufferUpdate: (@MainActor (CGRect) -> Void)?
    /// Called on the main actor when the remote cursor shape changes.
    @ObservationIgnored var onCursorUpdate: (@MainActor () -> Void)?
    /// Called once per successful connection with the addresses the host resolved to, so the
    /// library can remember them for the next address check.
    @ObservationIgnored var onAddressesVerified: (@MainActor ([String]) -> Void)?

    // MARK: Private

    private let credentials: any CredentialStore
    private let resolver: any HostResolving
    /// Addresses from the last successful connection. Starts from the library and follows
    /// connections made in this session, so a Retry compares against the latest.
    @ObservationIgnored private var knownAddresses: [String]
    @ObservationIgnored private var resolutionTask: Task<[String]?, Never>?
    /// Identifies the stored-password request waiting on the address check.
    @ObservationIgnored private var storedPasswordRequestID = 0
    @ObservationIgnored private var pendingStoredPassword: String?
    @ObservationIgnored private var connection: VNCConnection?
    @ObservationIgnored private var engineDelegate: EngineDelegate?
    @ObservationIgnored private var attemptID = 0
    @ObservationIgnored private var pendingCredentialCompletion: ((VNCCredential?) -> Void)?
    @ObservationIgnored private var pendingRequiresUsername = false
    @ObservationIgnored private var allowStoredPassword = true
    @ObservationIgnored private var nextPromptError: String?
    @ObservationIgnored private var credentialsSupplied = false
    @ObservationIgnored private var usedStoredPassword = false
    @ObservationIgnored private var credentialCancelledByUser = false
    @ObservationIgnored private var enteredUsername: String?
    @ObservationIgnored private var passwordToPersist: String?
    @ObservationIgnored private var userRequestedDisconnect = false
    @ObservationIgnored private var disconnectMessage: String?
    @ObservationIgnored private var wasConnectedThisAttempt = false
    @ObservationIgnored private var dragModifiers: [ModifierKey] = []
    @ObservationIgnored private var pasteboardObserver: NSObjectProtocol?

    /// How long the address lookup may hold back the saved password before it counts as
    /// "couldn't be checked".
    private static let resolutionTimeout: TimeInterval = 3

    init(screen: SavedScreen, credentials: any CredentialStore,
         resolver: any HostResolving = SystemHostResolver()) {
        self.screen = screen
        self.displayPreference = screen.displayPreference
        self.credentials = credentials
        self.resolver = resolver
        self.knownAddresses = screen.knownAddresses
        self.controlMode = screen.controlMode
        self.isObserveOnly = screen.observeOnly
    }

    // MARK: - Lifecycle

    /// Starts a fresh connection. A stored password is tried first.
    func connect() {
        switch state {
        case .connecting, .authenticating, .connected:
            return
        case .idle, .failed, .disconnected:
            break
        }
        // Keep a one-time username only across authentication retries in this attempt.
        enteredUsername = nil
        startPasteboardObservation()
        startAttempt(allowStoredPassword: true, promptError: nil)
    }

    /// Closes the connection. When `message` is given the session ends in `.failed(message)`
    /// so the user sees why (for example after a long time in the background).
    func disconnect(message: String? = nil) {
        passwordToPersist = nil
        enteredUsername = nil
        if state == .connected { onControlEnding?() }
        answerPendingCredential(with: nil)
        credentialRequest = nil
        clearAddressChange()
        dragModifiers = []

        guard let connection else {
            if let message {
                state = .failed(message)
            } else if state != .idle {
                state = .disconnected
            }
            return
        }

        userRequestedDisconnect = true
        disconnectMessage = message
        connection.disconnect()
        state = message.map { State.failed($0) } ?? .disconnected
    }

    /// Disconnects and stops observing the pasteboard. Call when the session view goes away.
    func shutdown() {
        PerformanceProbe.stop()
        disconnect()
        if let pasteboardObserver {
            NotificationCenter.default.removeObserver(pasteboardObserver)
        }
        pasteboardObserver = nil
        onFramebufferUpdate = nil
        onCursorUpdate = nil
        onAddressesVerified = nil
        onDisplayPreference = nil
        resolutionTask?.cancel()
    }

    func requestFit() {
        requestScaling(.fit)
    }

    func requestScaling(_ scaling: SessionScaling) {
        scalingRequest = ScalingRequest(scaling: scaling, id: scalingRequest.id + 1)
    }

    // MARK: - Credentials

    func submitCredentials(username: String, password: String, savePassword: Bool) {
        guard pendingCredentialCompletion != nil else { return }
        credentialRequest = nil
        let credential: VNCCredential
        if pendingRequiresUsername {
            enteredUsername = username
            credential = VNCUsernamePasswordCredential(username: username, password: password)
        } else {
            credential = VNCPasswordCredential(password: password)
        }
        let matches = screen.matchesScreenLogin(username, requiresUsername: pendingRequiresUsername)
        passwordToPersist = savePassword && matches ? password : nil
        credentialsSupplied = true
        usedStoredPassword = false
        state = .connecting
        answerPendingCredential(with: credential)
    }

    /// The user trusts the changed address: send the saved password.
    func confirmAddressChange() {
        guard addressChange != nil, let stored = pendingStoredPassword else { return }
        addressChange = nil
        pendingStoredPassword = nil
        sendStoredPassword(stored)
    }

    /// The user doesn't trust the changed address: the saved password is never sent and the
    /// connection ends.
    func declineAddressChange() {
        guard addressChange != nil else { return }
        disconnect(message: "Connection cancelled because \(screen.name)'s address changed. The saved password was not sent.")
    }

    func cancelCredentials() {
        guard pendingCredentialCompletion != nil else { return }
        credentialRequest = nil
        credentialCancelledByUser = true
        answerPendingCredential(with: nil)
    }

    // MARK: - Pointer input

    private var canSendInput: Bool {
        !isObserveOnly && state == .connected && connection != nil
    }

    func pointerMove(to point: CGPoint) {
        let p = clamp(point)
        cursorPosition = p
        guard canSendInput, let connection else { return }
        let (x, y) = engineCoordinates(p)
        connection.mouseMove(x: x, y: y)
    }

    /// Presses a button and keeps it held (for drags). Active toolbar modifiers are pressed
    /// with it and released by the matching `pointerUp`.
    func pointerDown(_ button: PointerButton, at point: CGPoint) {
        let p = clamp(point)
        cursorPosition = p
        guard canSendInput, let connection else { return }
        let (x, y) = engineCoordinates(p)
        releaseDragModifiers()
        dragModifiers = modifiers.active
        pressModifiers(dragModifiers)
        connection.mouseButtonDown(engineButton(button), x: x, y: y)
    }

    func pointerUp(_ button: PointerButton, at point: CGPoint) {
        let p = clamp(point)
        cursorPosition = p
        guard canSendInput, let connection else { return }
        let (x, y) = engineCoordinates(p)
        connection.mouseButtonUp(engineButton(button), x: x, y: y)
        if !dragModifiers.isEmpty {
            releaseModifiers(dragModifiers)
            dragModifiers = []
            modifiers.consumeOnce()
        }
    }

    func click(at point: CGPoint, button: PointerButton = .left, count: Int = 1) {
        let p = clamp(point)
        cursorPosition = p
        guard canSendInput, let connection else { return }
        let (x, y) = engineCoordinates(p)
        let mods = modifiers.active
        pressModifiers(mods)
        let vncButton = engineButton(button)
        for _ in 0..<max(1, count) {
            connection.mouseButtonDown(vncButton, x: x, y: y)
            connection.mouseButtonUp(vncButton, x: x, y: y)
        }
        releaseModifiers(mods)
        if !mods.isEmpty {
            modifiers.consumeOnce()
        }
    }

    func doubleClick(at point: CGPoint) {
        click(at: point, button: .left, count: 2)
    }

    func rightClick(at point: CGPoint) {
        click(at: point, button: .right, count: 1)
    }

    /// Sends wheel steps at a framebuffer point. Positive `dy` scrolls toward the top of the
    /// document (wheel up), positive `dx` scrolls toward the left (wheel left). With natural
    /// scrolling this equals the direction the fingers moved.
    func scroll(dx: Int, dy: Int, at point: CGPoint) {
        let p = clamp(point)
        cursorPosition = p
        guard canSendInput, let connection else { return }
        let (x, y) = engineCoordinates(p)
        if dy > 0 {
            connection.mouseWheel(.up, x: x, y: y, steps: UInt32(dy))
        } else if dy < 0 {
            connection.mouseWheel(.down, x: x, y: y, steps: UInt32(-dy))
        }
        if dx > 0 {
            connection.mouseWheel(.left, x: x, y: y, steps: UInt32(dx))
        } else if dx < 0 {
            connection.mouseWheel(.right, x: x, y: y, steps: UInt32(-dx))
        }
    }

    // MARK: - Keyboard input

    /// Taps a key with the active toolbar modifiers held, then consumes one-shot modifiers.
    func keyTap(_ keysym: UInt32) {
        onBeforeNonPointerInput?()
        guard canSendInput, let connection else { return }
        let mods = modifiers.active
        pressModifiers(mods)
        connection.keyDown(VNCKeyCode(keysym))
        connection.keyUp(VNCKeyCode(keysym))
        releaseModifiers(mods)
        if !mods.isEmpty {
            modifiers.consumeOnce()
        }
    }

    /// Sends a macOS shortcut with exactly its own modifiers. Latched toolbar modifiers are
    /// left alone.
    func sendShortcut(_ shortcut: SystemShortcut) {
        onBeforeNonPointerInput?()
        guard canSendInput, let connection else { return }
        pressModifiers(shortcut.modifiers)
        connection.keyDown(VNCKeyCode(shortcut.keysym))
        connection.keyUp(VNCKeyCode(shortcut.keysym))
        releaseModifiers(shortcut.modifiers)
    }

    /// Raw key down, used by the hardware keyboard path. No toolbar modifiers are applied.
    func keyDown(_ keysym: UInt32) {
        guard canSendInput, let connection else { return }
        connection.keyDown(VNCKeyCode(keysym))
    }

    /// Raw key up, used by the hardware keyboard path.
    func keyUp(_ keysym: UInt32) {
        guard canSendInput, let connection else { return }
        connection.keyUp(VNCKeyCode(keysym))
    }

    /// Types text. A single character goes through `keyTap` so latched toolbar modifiers
    /// apply (for example Command then "c"). Longer text is typed as is.
    func typeText(_ text: String) {
        onBeforeNonPointerInput?()
        guard canSendInput, let connection else { return }
        if text.count == 1, let character = text.first {
            if let keysym = X11Keysym.keysym(for: character) {
                keyTap(keysym)
            }
            return
        }
        for character in text {
            guard let keysym = X11Keysym.keysym(for: character) else { continue }
            connection.keyDown(VNCKeyCode(keysym))
            connection.keyUp(VNCKeyCode(keysym))
        }
    }

    // MARK: - Clipboard

    /// Puts text on the remote clipboard once, whether or not clipboard sync is on. The text
    /// goes straight to the engine; the local pasteboard is neither read nor written here.
    func sendClipboard(_ text: String) {
        onBeforeNonPointerInput?()
        guard canUseClipboard, !text.isEmpty, let connection else { return }
        connection.sendClipboardText(text)
    }

    // MARK: - Attempts

    private func startAttempt(allowStoredPassword: Bool, promptError: String?) {
        attemptID += 1
        self.allowStoredPassword = allowStoredPassword
        nextPromptError = promptError
        credentialsSupplied = false
        usedStoredPassword = false
        credentialCancelledByUser = false
        userRequestedDisconnect = false
        disconnectMessage = nil
        wasConnectedThisAttempt = false
        passwordToPersist = nil
        credentialRequest = nil
        clearAddressChange()
        dragModifiers = []
        currentFramebuffer = nil
        image = nil
        displayRegion = .zero
        framebufferSize = .zero
        reportedDisplays = []
        rebuildLayout()
        state = .connecting

        // Look the host up alongside the engine, so the answer is usually ready by the time a
        // saved password is needed. The engine itself still connects by name.
        let resolver = self.resolver
        let lookupHost = screen.host
        let lookupPort = screen.port
        let timeout = Self.resolutionTimeout
        resolutionTask?.cancel()
        resolutionTask = Task.detached {
            await resolver.resolve(host: lookupHost, port: lookupPort, timeout: timeout)
        }

        let port = UInt16(clamping: screen.port)
        let inputMode: VNCConnection.Settings.InputMode = screen.observeOnly
            ? VNCConnection.Settings.InputMode.none
            : VNCConnection.Settings.InputMode.forwardKeyboardShortcutsEvenIfInUseLocally
        let settings = VNCConnection.Settings(
            isDebugLoggingEnabled: false,
            hostname: screen.host.trimmingCharacters(in: .whitespacesAndNewlines),
            port: port,
            isShared: true,
            isScalingEnabled: false,
            useDisplayLink: false,
            inputMode: inputMode,
            // Off unless the screen has Clipboard Sync on. With redirection on, the engine
            // polls the general pasteboard while connected and sends changes made after
            // connecting, and writes text from the server into it.
            isClipboardRedirectionEnabled: screen.redirectsClipboard,
            colorDepth: .depth24Bit,
            frameEncodings: .default,
            allowsUnauthenticated: screen.allowsUnauthenticated
        )

        let newConnection = VNCConnection(settings: settings)
        let delegate = EngineDelegate(session: self, attemptID: attemptID)
        newConnection.delegate = delegate
        connection = newConnection
        engineDelegate = delegate
        if isObserveOnly { newConnection.setClipboardRedirectionPaused(true) }
        newConnection.connect()
    }

    private func answerPendingCredential(with credential: VNCCredential?) {
        guard let completion = pendingCredentialCompletion else { return }
        pendingCredentialCompletion = nil
        completion(credential)
    }

    // MARK: - Engine events (main actor)

    fileprivate func engineStateDidChange(status: VNCConnection.Status, error: Error?, attemptID: Int) {
        guard attemptID == self.attemptID else { return }
        switch status {
        case .connecting:
            if state != .authenticating, !userRequestedDisconnect {
                state = .connecting
            }
        case .connected:
            guard !userRequestedDisconnect else { return }
            isUnauthenticated = connection?.isUnauthenticated ?? false
            PerformanceProbe.start()
            wasConnectedThisAttempt = true
            credentialRequest = nil
            clearAddressChange()
            state = .connected
            applyDisplay(cursor: cursorPosition, force: true)
            persistPasswordChoice()
            enteredUsername = nil
            if !isUnauthenticated { reportVerifiedAddresses() }
        case .disconnecting:
            break
        case .disconnected:
            handleEngineDisconnect(error: error)
        }
    }

    fileprivate func engineNeedsCredential(requiresUsername: Bool,
                                           attemptID: Int,
                                           completion: @escaping (VNCCredential?) -> Void) {
        guard attemptID == self.attemptID, !userRequestedDisconnect else {
            completion(nil)
            return
        }
        // Never leave an earlier request hanging.
        answerPendingCredential(with: nil)

        let username = enteredUsername ?? screen.username

        if allowStoredPassword {
            allowStoredPassword = false
            let stored: String?
            do { stored = try credentials.password(for: screen.id) }
            catch {
                stored = nil
                nextPromptError = "Could not read the Keychain. Enter a password to sign in once or cancel and retry."
            }
            if let stored, !stored.isEmpty, screen.matchesScreenLogin(username, requiresUsername: requiresUsername) {
                // Hold the saved password until the address check says where it would go.
                pendingCredentialCompletion = completion
                pendingRequiresUsername = requiresUsername
                checkAddressThenSend(stored, attemptID: attemptID)
                return
            }
        }

        pendingCredentialCompletion = completion
        pendingRequiresUsername = requiresUsername
        state = .authenticating
        credentialRequest = CredentialRequest(requiresUsername: requiresUsername,
                                              suggestedUsername: username,
                                              errorMessage: nextPromptError)
        nextPromptError = nil
    }

    // MARK: - Address check (#29)

    private func checkAddressThenSend(_ stored: String, attemptID: Int) {
        storedPasswordRequestID += 1
        let requestID = storedPasswordRequestID
        let known = knownAddresses
        let lookup = resolutionTask
        Task { @MainActor [weak self] in
            let resolved = await lookup?.value
            guard let self,
                  attemptID == self.attemptID,
                  requestID == self.storedPasswordRequestID,
                  self.pendingCredentialCompletion != nil,
                  !self.userRequestedDisconnect else { return }
            switch AddressTrust.decision(known: known, resolved: resolved) {
            case .sendSavedPassword:
                self.sendStoredPassword(stored)
            case .ask(let previous, let current):
                self.pendingStoredPassword = stored
                self.addressChange = AddressChangeRequest(previous: previous, current: current)
            }
        }
    }

    private func sendStoredPassword(_ stored: String) {
        guard pendingCredentialCompletion != nil else { return }
        credentialsSupplied = true
        usedStoredPassword = true
        let username = screen.username
        if pendingRequiresUsername {
            answerPendingCredential(with: VNCUsernamePasswordCredential(username: username, password: stored))
        } else {
            answerPendingCredential(with: VNCPasswordCredential(password: stored))
        }
    }

    private func clearAddressChange() {
        addressChange = nil
        pendingStoredPassword = nil
        storedPasswordRequestID += 1
    }

    /// After a successful connection, remembers where the host was so the next connection can
    /// tell if it moved. A failed lookup leaves the remembered addresses alone.
    private func reportVerifiedAddresses() {
        let attemptID = self.attemptID
        let lookup = resolutionTask
        Task { @MainActor [weak self] in
            guard let resolved = await lookup?.value, !resolved.isEmpty,
                  let self, attemptID == self.attemptID, self.state == .connected else { return }
            self.knownAddresses = AddressTrust.normalized(resolved)
            self.onAddressesVerified?(resolved)
        }
    }

    fileprivate func engineFramebufferChanged(_ framebuffer: VNCFramebuffer, attemptID: Int) {
        guard attemptID == self.attemptID else { return }
        let size = CGSize(width: CGFloat(framebuffer.size.width), height: CGFloat(framebuffer.size.height))
        if size != framebufferSize {
            framebufferSize = size
            if cursorPosition == .zero || cursorPosition.x >= size.width || cursorPosition.y >= size.height {
                cursorPosition = CGPoint(x: size.width / 2, y: size.height / 2)
            }
        }
        currentFramebuffer = framebuffer
        reportedDisplays = framebuffer.screens.map { DisplayRegion(id: $0.id, rect: $0.cgFrame) }
        rebuildLayout()
        applyDisplay(cursor: cursorPosition, force: true)
        image = Self.makeImage(from: framebuffer)
        onFramebufferUpdate?(CGRect(origin: .zero, size: size))
    }

    fileprivate func engineFramebufferUpdated(_ framebuffer: VNCFramebuffer, dirty: CGRect, attemptID: Int) {
        guard attemptID == self.attemptID else { return }
        let size = CGSize(width: CGFloat(framebuffer.size.width), height: CGFloat(framebuffer.size.height))
        guard framebuffer === currentFramebuffer, size == framebufferSize else {
            // A resize callback is still on its way; it will redraw everything.
            return
        }
        // Servers can still send the entire desktop. Avoid drawing off-screen updates.
        guard dirty.intersects(displayRegion) else { return }
        image = Self.makeImage(from: framebuffer)
        onFramebufferUpdate?(dirty.intersection(displayRegion))
    }

    fileprivate func engineCursorUpdated(image: CGImage?, hotspot: CGPoint, attemptID: Int) {
        guard attemptID == self.attemptID else { return }
        cursorImage = image
        cursorHotspot = hotspot
        onCursorUpdate?()
    }

    private func handleEngineDisconnect(error: Error?) {
        currentFramebuffer = nil
        passwordToPersist = nil
        PerformanceProbe.stop()
        remoteClipboardText = nil
        let wasConnected = wasConnectedThisAttempt
        connection?.delegate = nil
        connection = nil
        engineDelegate = nil
        pendingCredentialCompletion = nil
        credentialRequest = nil
        clearAddressChange()
        dragModifiers = []
        image = nil

        if userRequestedDisconnect {
            state = disconnectMessage.map { State.failed($0) } ?? .disconnected
            return
        }

        if credentialCancelledByUser {
            state = .failed("Sign in was cancelled.")
            return
        }

        if let error, credentialsSupplied, !wasConnected, Self.isRejectedCredential(error) {
            let message = usedStoredPassword
                ? "The saved password was not accepted. Enter it again."
                : "The user name or password was not accepted."
            startAttempt(allowStoredPassword: false, promptError: message)
            return
        }

        state = .failed(failureMessage(for: error, wasConnected: wasConnected))
    }

    private func persistPasswordChoice() {
        guard let password = passwordToPersist else { return }
        passwordToPersist = nil
        guard !isUnauthenticated else { return }
        do { try credentials.setPassword(password, for: screen.id) }
        catch { passwordSaveFailed = true }
    }

    // MARK: - Pasteboard

    private func startPasteboardObservation() {
        guard pasteboardObserver == nil, screen.redirectsClipboard else { return }
        pasteboardObserver = NotificationCenter.default.addObserver(
            forName: UIPasteboard.changedNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.pasteboardDidChange()
            }
        }
    }

    private func pasteboardDidChange() {
        // Observed only while Clipboard Sync is on. This notification fires only for changes
        // made inside this app, which while a session is open means text the engine received
        // from the server. (The engine separately polls the pasteboard for changes made
        // anywhere, including other apps, and sends those to the server.)
        guard canUseClipboard else { return }
        guard let text = UIPasteboard.general.string, !text.isEmpty else { return }
        remoteClipboardText = text
        remoteClipboardEventCount += 1
    }

    // MARK: - Helpers

    private func clamp(_ point: CGPoint) -> CGPoint {
        let maxX = max(0, framebufferSize.width - 1)
        let maxY = max(0, framebufferSize.height - 1)
        return CGPoint(x: min(max(point.x, 0), maxX), y: min(max(point.y, 0), maxY))
    }

    private func engineCoordinates(_ point: CGPoint) -> (UInt16, UInt16) {
        let x = UInt16(clamping: Int(point.x.rounded(.down)))
        let y = UInt16(clamping: Int(point.y.rounded(.down)))
        return (x, y)
    }

    private func engineButton(_ button: PointerButton) -> VNCMouseButton {
        switch button {
        case .left: return .left
        case .middle: return .middle
        case .right: return .right
        }
    }

    private func pressModifiers(_ mods: [ModifierKey]) {
        guard let connection else { return }
        for key in mods {
            connection.keyDown(VNCKeyCode(key.keysym))
        }
    }

    private func releaseModifiers(_ mods: [ModifierKey]) {
        guard let connection else { return }
        for key in mods.reversed() {
            connection.keyUp(VNCKeyCode(key.keysym))
        }
    }

    private func releaseDragModifiers() {
        guard !dragModifiers.isEmpty else { return }
        releaseModifiers(dragModifiers)
        dragModifiers = []
    }

    private func failureMessage(for error: Error?, wasConnected: Bool) -> String {
        guard let error else {
            return wasConnected
                ? "The remote computer ended the session."
                : "The connection was closed before it was ready."
        }
        let chain = Self.errorChain(error)
        for cause in chain {
            if let vnc = cause as? VNCError, case .authentication(.unauthenticatedConnectionRefused) = vnc {
                return "This computer allows connections without a password. Enable authentication on the computer before reconnecting."
            }
        }
        return ConnectionFailureMessage.text(
            for: Self.failureKind(chain),
            host: screen.host,
            port: screen.port,
            wasConnected: wasConnected,
            detail: Self.describe(chain.last ?? error)
        )
    }

    /// The engine wraps network errors (VNCError → ConnectionError → NWError); returns
    /// the error and everything it wraps, outermost first.
    private static func errorChain(_ error: Error) -> [Error] {
        var chain: [Error] = [error]
        var current: Error? = error
        while let next = current.flatMap(underlying) {
            chain.append(next)
            current = next
        }
        return chain
    }

    private static func underlying(_ error: Error) -> Error? {
        if let vncError = error as? VNCError, case .connection(let connectionError) = vncError {
            return connectionError
        }
        if let connectionError = error as? VNCError.ConnectionError {
            switch connectionError {
            case .failed(let inner), .closedDuringHandshake(_, let inner): return inner
            default: return nil
            }
        }
        return nil
    }

    private static func failureKind(_ chain: [Error]) -> ConnectionFailureKind {
        let kind = ConnectionFailureKind.classify(chain)
        guard kind == .other else { return kind }
        // A bare close from the engine (no network error underneath) means the other side hung up.
        if let last = chain.last as? VNCError.ConnectionError {
            switch last {
            case .closed, .closedDuringHandshake(_, nil): return .closedByRemote
            default: break
            }
        }
        return .other
    }

    private static func describe(_ error: Error) -> String {
        if let localized = error as? LocalizedError, let description = localized.errorDescription {
            return description
        }
        return error.localizedDescription
    }

    private static func isRejectedCredential(_ error: Error) -> Bool {
        if let vncError = error as? VNCError {
            switch vncError {
            case .authentication(let authError):
                switch authError {
                case .securityHandshakingFailed, .ardAuthenticationFailed, .ultraVNCMSLogonIIAuthenticationFailed:
                    return true
                default:
                    return false
                }
            case .connection(let connectionError):
                return isClosedDuringSecurityResult(connectionError)
            default:
                return false
            }
        }
        if let connectionError = error as? VNCError.ConnectionError {
            return isClosedDuringSecurityResult(connectionError)
        }
        return false
    }

    /// Some servers drop the connection instead of sending a failure result after a wrong
    /// password. The engine reports that as a close during the security result phase.
    private static func isClosedDuringSecurityResult(_ error: VNCError.ConnectionError) -> Bool {
        switch error {
        case .closedDuringHandshake(let phase, _):
            return phase.contains("Security Type Result")
        default:
            return false
        }
    }

    /// Wraps the engine's pixel memory in a CGImage without copying. The provider retains the
    /// framebuffer object, so the memory stays valid for as long as the image is alive even if
    /// the engine replaces the framebuffer after a resize. Pixels are 32 bit little endian
    /// BGRX, which is what RoyalVNCKit writes for its forced 24 bit depth pixel format.
    private static func makeImage(from framebuffer: VNCFramebuffer) -> CGImage? {
        let width = Int(framebuffer.size.width)
        let height = Int(framebuffer.size.height)
        guard width > 0, height > 0 else { return nil }
        let byteCount = framebuffer.surfaceByteCount
        let bytesPerRow = byteCount / height
        guard bytesPerRow >= width * 4 else { return nil }

        let info = Unmanaged.passRetained(framebuffer).toOpaque()
        guard let provider = CGDataProvider(
            dataInfo: info,
            data: UnsafeRawPointer(framebuffer.surfaceAddress),
            size: byteCount,
            releaseData: { info, _, _ in
                guard let info else { return }
                Unmanaged<VNCFramebuffer>.fromOpaque(info).release()
            }
        ) else {
            return nil
        }

        let bitmapInfo = CGBitmapInfo(rawValue: CGBitmapInfo.byteOrder32Little.rawValue
                                      | CGImageAlphaInfo.noneSkipFirst.rawValue)
        return CGImage(width: width,
                       height: height,
                       bitsPerComponent: 8,
                       bitsPerPixel: 32,
                       bytesPerRow: bytesPerRow,
                       space: colorSpace,
                       bitmapInfo: bitmapInfo,
                       provider: provider,
                       decode: nil,
                       shouldInterpolate: false,
                       intent: .defaultIntent)
    }

    private static let colorSpace: CGColorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
}

// MARK: - Engine delegate

/// Receives RoyalVNCKit delegate callbacks on the engine's own queues and forwards them to
/// the main actor. One instance per connection attempt so stale callbacks can be ignored.
private final class EngineDelegate: NSObject, VNCConnectionDelegate {
    weak var session: RemoteSession?
    let attemptID: Int

    private let lock = NSLock()
    private var dirtyRect = CGRect.null
    private var redrawScheduled = false
    private var pendingFramebuffer: VNCFramebuffer?
    private var lastRedraw: CFAbsoluteTime = 0

    /// Upper bound on redraws; each redraw hands a full frame to Core Animation.
    private static let minimumRedrawInterval: CFAbsoluteTime = 1.0 / 60.0

    init(session: RemoteSession, attemptID: Int) {
        self.session = session
        self.attemptID = attemptID
        super.init()
    }

    func connection(_ connection: VNCConnection,
                    stateDidChange connectionState: VNCConnection.ConnectionState) {
        let status = connectionState.status
        let error = connectionState.error
        let attemptID = self.attemptID
        DispatchQueue.main.async { [weak self] in
            MainActor.assumeIsolated {
                self?.session?.engineStateDidChange(status: status, error: error, attemptID: attemptID)
            }
        }
    }

    func connection(_ connection: VNCConnection,
                    credentialFor authenticationType: VNCAuthenticationType,
                    completion: @escaping (VNCCredential?) -> Void) {
        let requiresUsername = authenticationType.requiresUsername
        let attemptID = self.attemptID
        DispatchQueue.main.async { [weak self] in
            MainActor.assumeIsolated {
                guard let session = self?.session else {
                    completion(nil)
                    return
                }
                session.engineNeedsCredential(requiresUsername: requiresUsername,
                                              attemptID: attemptID,
                                              completion: completion)
            }
        }
    }

    func connection(_ connection: VNCConnection,
                    didCreateFramebuffer framebuffer: VNCFramebuffer) {
        forwardFramebufferChange(framebuffer)
    }

    func connection(_ connection: VNCConnection,
                    didResizeFramebuffer framebuffer: VNCFramebuffer) {
        forwardFramebufferChange(framebuffer)
    }

    func connection(_ connection: VNCConnection,
                    didUpdateFramebuffer framebuffer: VNCFramebuffer,
                    x: UInt16, y: UInt16,
                    width: UInt16, height: UInt16) {
        PerformanceProbe.incoming(width: width, height: height,
                                  framebufferWidth: Int(framebuffer.size.width),
                                  framebufferHeight: Int(framebuffer.size.height))
        let rect = CGRect(x: CGFloat(x), y: CGFloat(y), width: CGFloat(width), height: CGFloat(height))
        lock.lock()
        // A layout change may replace the surface without changing its dimensions.
        // Keep the newest buffer when a draw for the previous one is still queued.
        if pendingFramebuffer !== framebuffer { dirtyRect = .null }
        pendingFramebuffer = framebuffer
        dirtyRect = dirtyRect.union(rect)
        let shouldSchedule = !redrawScheduled
        redrawScheduled = true
        let elapsed = CFAbsoluteTimeGetCurrent() - lastRedraw
        lock.unlock()
        guard shouldSchedule else { return }

        // Coalesce: many region updates arrive per server frame, so redraw at most once per
        // display refresh with the union of everything that changed.
        let delay = max(0, Self.minimumRedrawInterval - elapsed)
        let attemptID = self.attemptID
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            guard let self else { return }
            self.lock.lock()
            let latest = self.pendingFramebuffer
            self.pendingFramebuffer = nil
            let dirty = self.dirtyRect
            self.dirtyRect = .null
            self.redrawScheduled = false
            self.lastRedraw = CFAbsoluteTimeGetCurrent()
            self.lock.unlock()
            MainActor.assumeIsolated {
                if let latest { self.session?.engineFramebufferUpdated(latest, dirty: dirty, attemptID: attemptID) }
            }
        }
    }

    func connection(_ connection: VNCConnection,
                    didUpdateCursor cursor: VNCCursor) {
        let image = cursor.isEmpty ? nil : cursor.cgImage
        let hotspot = cursor.cgHotspot
        let attemptID = self.attemptID
        DispatchQueue.main.async { [weak self] in
            MainActor.assumeIsolated {
                self?.session?.engineCursorUpdated(image: image, hotspot: hotspot, attemptID: attemptID)
            }
        }
    }

    private func forwardFramebufferChange(_ framebuffer: VNCFramebuffer) {
        let attemptID = self.attemptID
        DispatchQueue.main.async { [weak self] in
            MainActor.assumeIsolated {
                self?.session?.engineFramebufferChanged(framebuffer, attemptID: attemptID)
            }
        }
    }
}

/// Scaling choices in the session Options menu.
enum SessionScaling: String, CaseIterable {
    case fit
    case fill
    case actualSize

    var title: String {
        switch self {
        case .fit: return "Fit"
        case .fill: return "Fill"
        case .actualSize: return "Actual Size"
        }
    }

    var systemImage: String {
        switch self {
        case .fit: return "arrow.down.right.and.arrow.up.left"
        case .fill: return "arrow.up.left.and.arrow.down.right"
        case .actualSize: return "1.magnifyingglass"
        }
    }
}

struct ScalingRequest: Equatable {
    let scaling: SessionScaling
    let id: Int
}
