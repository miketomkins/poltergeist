import SwiftUI
import UIKit
import PoltergeistCore
import PoltergeistSSH

/// Something the editor sheet can be opened for.
struct EditorTarget: Identifiable {
    let id = UUID()
    let draft: SavedScreen
    let isNew: Bool
}

/// Pending add or rename of a group, driving the name alert.
enum GroupPrompt: Identifiable {
    case new
    case rename(ScreenGroup)

    var id: String {
        switch self {
        case .new: return "new"
        case .rename(let group): return group.id.uuidString
        }
    }

    var title: String {
        switch self {
        case .new: return "New Group"
        case .rename: return "Rename Group"
        }
    }
}

@MainActor
struct LibraryView: View {
    let store: LibraryStore
    let credentials: CredentialStore
    let sshKeys: SSHKeyMaterialStore

    @State private var browser = BonjourBrowser()
    @State private var editor: EditorTarget?
    @State private var sessionScreen: SavedScreen?
    @State private var terminalScreen: SavedScreen?
    @State private var pendingDelete: SavedScreen?
    @State private var deletionError: String?
    @State private var groupPrompt: GroupPrompt?
    @State private var groupName = ""
    @State private var groupToDelete: ScreenGroup?
    @State private var showsSetupHelp = false
    @State private var showsSSHKeys = false
    @State private var thumbnailImages: ThumbnailImages
    @AppStorage(LibraryLayout.storageKey) private var layoutRaw = LibraryLayout.grid.rawValue
    @AppStorage(LibrarySortOrder.storageKey) private var sortRaw = LibrarySortOrder.custom.rawValue

    init(store: LibraryStore, credentials: CredentialStore, sshKeys: SSHKeyMaterialStore) {
        self.store = store
        self.credentials = credentials
        self.sshKeys = sshKeys
        _thumbnailImages = State(initialValue: ThumbnailImages(library: store))
    }

    private var layout: LibraryLayout {
        LibraryLayout(rawValue: layoutRaw) ?? .grid
    }

    private var sortOrder: LibrarySortOrder {
        LibrarySortOrder(rawValue: sortRaw) ?? .custom
    }

    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    // MARK: Derived data

    private var sortedGroups: [ScreenGroup] {
        store.groups.sorted {
            if $0.sortIndex != $1.sortIndex { return $0.sortIndex < $1.sortIndex }
            return $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
        }
    }

    private var ungroupedScreens: [SavedScreen] {
        store.screens(in: nil, sortedBy: sortOrder)
    }

    private var nearbyHosts: [DiscoveredHost] {
        browser.hosts.filter { !isSaved($0) }
    }

    private var nearbyHasStatusRow: Bool {
        switch browser.state {
        case .permissionDenied, .failed: return true
        default: return false
        }
    }

    private var showsNearbySection: Bool {
        !nearbyHosts.isEmpty || nearbyHasStatusRow
    }

    private var showsEmptyState: Bool {
        store.screens.isEmpty && store.groups.isEmpty && !showsNearbySection
    }

    private func normalizedHost(_ value: String) -> String {
        var result = value.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        if result.hasSuffix(".") { result.removeLast() }
        if result.hasSuffix(".local") { result.removeLast(6) }
        return result
    }

    private func isInLibrary(_ screen: SavedScreen) -> Bool {
        store.screens.contains { $0.id == screen.id }
    }

    private func isSaved(_ discovered: DiscoveredHost) -> Bool {
        let discoveredHost = normalizedHost(discovered.host)
        let discoveredName = discovered.name.lowercased()
        return store.screens.contains { screen in
            guard screen.port == discovered.port else { return false }
            return normalizedHost(screen.host) == discoveredHost
                || screen.name.lowercased() == discoveredName
        }
    }

    // MARK: Body

    var body: some View {
        NavigationStack {
            Group {
                if let failure = store.loadFailure {
                    recoveryView(failure)
                } else if showsEmptyState {
                    emptyState
                } else {
                    libraryContent
                }
            }
            .navigationTitle("Poltergeist")
            .safeAreaInset(edge: .top) {
                if let message = deletionError {
                    failureBanner(message) { deletionError = nil }
                } else if store.saveFailed {
                    failureBanner("Changes weren’t saved. Check available storage and try the change again.") {
                        store.dismissSaveFailure()
                    }
                }
            }
            .toolbar {
                if store.loadFailure == nil {
                    ToolbarItem(placement: .topBarLeading) {
                        groupsMenu
                            .accessibilityIdentifier(AXID.Library.groupsMenu)
                    }
                    ToolbarItem(placement: .topBarTrailing) {
                        displayMenu
                            .accessibilityIdentifier(AXID.Library.displayMenu)
                    }
                    ToolbarItem(placement: .topBarTrailing) {
                        Button {
                            newScreen()
                        } label: {
                            Label("New Screen", systemImage: "plus")
                        }
                        .accessibilityIdentifier(AXID.Library.newScreen)
                    }
                }
            }
            .confirmationDialog(
                "Delete this screen?",
                isPresented: presentedBinding($pendingDelete),
                titleVisibility: .visible,
                presenting: pendingDelete
            ) { screen in
                Button("Delete \"\(screen.name)\"", role: .destructive) {
                    delete(screen)
                }
                Button("Cancel", role: .cancel) {}
            } message: { _ in
                Text("The saved connection and its stored password will be removed.")
            }
            .fullScreenCover(item: $terminalScreen) { screen in
                TerminalSessionView(
                    screen: screen,
                    credentials: credentials,
                    resolveLogin: { terminalLogin(for: $0) },
                    onUpdate: { updated in
                        guard isInLibrary(updated) else { return false }
                        let saved = store.upsert(updated)
                        if !saved { store.dismissSaveFailure() } // Terminal reports the failure.
                        return saved
                    },
                    onConnected: {
                        if isInLibrary(screen) {
                            store.markConnected(screenID: screen.id)
                        }
                    },
                    onClose: { terminalScreen = nil }
                )
            }
        }
        .confirmationDialog(
            "Delete this group?",
            isPresented: presentedBinding($groupToDelete),
            titleVisibility: .visible,
            presenting: groupToDelete
        ) { group in
            Button("Delete \"\(group.name)\"", role: .destructive) {
                store.delete(groupID: group.id)
            }
            Button("Cancel", role: .cancel) {}
        } message: { _ in
            Text("Screens in this group are kept and moved to Screens.")
        }
        .alert(
            groupPrompt?.title ?? "Group",
            isPresented: presentedBinding($groupPrompt),
            presenting: groupPrompt
        ) { prompt in
            TextField("Group name", text: $groupName)
            Button("Save") { commitGroup(prompt) }
            Button("Cancel", role: .cancel) {}
        }
        .sheet(item: $editor) { target in
            ConnectionEditorView(
                store: store,
                credentials: credentials,
                sshKeys: sshKeys,
                draft: target.draft,
                isNew: target.isNew
            )
        }
        .sheet(isPresented: $showsSetupHelp) {
            ScreenSharingHelpView()
        }
        .sheet(isPresented: $showsSSHKeys) {
            SSHKeysView(store: store, keys: sshKeys)
        }
        .fullScreenCover(item: $sessionScreen) { screen in
            SessionView(
                screen: screen,
                credentials: credentials,
                canSavePassword: isInLibrary(screen),
                thumbnails: isInLibrary(screen) ? thumbnailImages : nil,
                onConnected: {
                    if isInLibrary(screen) {
                        store.markConnected(screenID: screen.id)
                    }
                },
                onDisplayPreference: { preference in
                    if isInLibrary(screen) { store.recordDisplay(preference, for: screen) }
                },
                onAddressesVerified: { addresses in
                    if isInLibrary(screen) {
                        store.recordAddresses(addresses, for: screen.id)
                    }
                },
                onClose: {
                    sessionScreen = nil
                }
            )
        }
        .onAppear { prepareLibrary() }
        .task(id: store.screens.map { store.previewCacheKey(for: $0.id) }) {
            await thumbnailImages.preload(store.screens.map(\.id))
        }
        .onDisappear { browser.stop() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active && sessionScreen == nil && terminalScreen == nil {
                if store.loadFailure == .unavailable { store.retryLoad() }
                prepareLibrary()
            }
        }
    }

    private func prepareLibrary() {
        guard store.loadFailure == nil else { return }
        browser.start()
    }

    private func recoveryView(_ failure: LibraryStore.LoadFailure) -> some View {
        EmptyStateView(
            systemImage: "externaldrive.badge.exclamationmark",
            title: failure == .malformed ? "Can’t Read Library" : "Library Unavailable",
            message: failure == .malformed
                ? "Your library file is unchanged. Check for an app update or restore a backup before retrying."
                : "Unlock your device and try again. Your library and previews are unchanged.",
            actionTitle: "Try Again",
            action: {
                store.retryLoad()
                prepareLibrary()
            }
        )
    }

    private func failureBanner(_ message: String, dismiss: @escaping () -> Void) -> some View {
        HStack {
            Label(message, systemImage: "exclamationmark.triangle")
                .font(.callout)
            Spacer()
            Button("Dismiss", action: dismiss)
        }
        .padding()
        .background(.regularMaterial)
    }

    // MARK: Empty state

    private var emptyState: some View {
        EmptyStateView(
            systemImage: "display",
            title: "No Screens Yet",
            message: "Add a Mac to start haunting it.",
            actionTitle: "Add Screen",
            action: { newScreen() },
            linkTitle: "How to turn on Screen Sharing",
            linkAction: { showsSetupHelp = true }
        )
    }

    // MARK: List

    @ViewBuilder
    private var libraryContent: some View {
        switch layout {
        case .grid: libraryGrid
        case .list: libraryList
        }
    }

    private var libraryList: some View {
        List {
            if showsNearbySection {
                nearbySection
            }
            ForEach(sortedGroups) { group in
                groupSection(group)
            }
            if !ungroupedScreens.isEmpty {
                Section("Screens") {
                    ForEach(ungroupedScreens) { screen in
                        screenRow(screen)
                    }
                }
            }
        }
    }

    // MARK: Grid

    /// Two or more columns normally; one wide column at accessibility text sizes so names fit.
    private var gridColumns: [GridItem] {
        if dynamicTypeSize.isAccessibilitySize {
            return [GridItem(.flexible(), alignment: .top)]
        }
        return [GridItem(.adaptive(minimum: 150, maximum: 260), spacing: 14, alignment: .top)]
    }

    private var libraryGrid: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 24) {
                if showsNearbySection {
                    gridSection(title: "Nearby", showsProgress: browser.state == .searching) {
                        LazyVGrid(columns: gridColumns, alignment: .leading, spacing: 16) {
                            ForEach(nearbyHosts) { discovered in
                                Button { connectToNearby(discovered) } label: {
                                    ScreenCard(
                                        seed: discovered.id,
                                        name: discovered.name,
                                        caption: "Nearby",
                                        symbolName: "desktopcomputer",
                                        thumbnail: nil,
                                        onSave: { saveNearby(discovered) }
                                    )
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel(discovered.name)
                                .accessibilityHint("Nearby. Connects without saving.")
                                .accessibilityIdentifier(AXID.Library.nearby(discovered.name))
                            }
                        }
                        if browser.state == .permissionDenied {
                            permissionDeniedRow
                        }
                        if case .failed(let message) = browser.state {
                            Label("Could not search for nearby Macs. \(message)", systemImage: "exclamationmark.triangle")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                ForEach(sortedGroups) { group in
                    let members = store.screens(in: group.id, sortedBy: sortOrder)
                    gridSection(title: group.name) {
                        if members.isEmpty {
                            EmptyStateView(
                                systemImage: "rectangle.dashed",
                                title: "No screens here",
                                message: "Move a screen into this group from its menu.",
                                size: .compact
                            )
                            .padding(.horizontal, 14)
                            .padding(.vertical, 6)
                            .background(Color(.tertiarySystemFill),
                                        in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        } else {
                            screenGrid(members)
                        }
                    }
                }
                if !ungroupedScreens.isEmpty {
                    gridSection(title: "Screens") {
                        screenGrid(ungroupedScreens)
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 24)
        }
    }

    private func gridSection<Content: View>(title: String, showsProgress: Bool = false,
                                            @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Text(title)
                    .font(.title3.bold())
                    .accessibilityAddTraits(.isHeader)
                if showsProgress {
                    ProgressView().controlSize(.mini)
                }
            }
            content()
        }
    }

    private func screenGrid(_ screens: [SavedScreen]) -> some View {
        LazyVGrid(columns: gridColumns, alignment: .leading, spacing: 16) {
            ForEach(screens) { screen in
                Button { connect(screen) } label: {
                    ScreenCard(
                        seed: screen.id.uuidString,
                        name: screen.name,
                        caption: screen.cardCaption,
                        symbolName: screen.os.symbolName,
                        thumbnail: screen.screenEnabled ? thumbnailImages.image(for: screen.id) : nil,
                        showsTerminalBadge: screen.sshEnabled,
                        isTerminalOnly: screen.opensTerminalOnTap
                    )
                }
                .buttonStyle(.plain)
                .accessibilityLabel(screen.name)
                .accessibilityValue(screen.cardCaption)
                .accessibilityHint(screen.opensTerminalOnTap ? "Opens a terminal." : "")
                .accessibilityIdentifier(AXID.Library.screen(screen.name))
                .contextMenu { screenActions(screen) }
            }
        }
    }

    @ViewBuilder
    private func screenActions(_ screen: SavedScreen) -> some View {
        if screen.screenEnabled {
            Button { connect(screen) } label: {
                Label("Connect", systemImage: "play.fill")
            }
        }
        if screen.sshEnabled {
            Button { openTerminal(screen) } label: {
                Label("Open Terminal", systemImage: "apple.terminal")
            }
        }
        Button { edit(screen) } label: {
            Label("Edit", systemImage: "pencil")
        }
        Button { duplicate(screen) } label: {
            Label("Duplicate Without Passwords", systemImage: "plus.square.on.square")
        }
        moveMenu(for: screen)
        Button(role: .destructive) { pendingDelete = screen } label: {
            Label("Delete", systemImage: "trash")
        }
    }

    /// Resolves a computer's terminal sign-in. Reads the private key only at connect time.
    private func terminalLogin(for screen: SavedScreen) -> TerminalLogin {
        let state = store.sshIdentityState(for: screen)
        switch state {
        case .password:
            return .password
        case .missing:
            return .missing(fingerprint: state.missingFingerprint ?? "")
        case .key(let record):
            do {
                guard let material = try sshKeys.material(for: record.id) else {
                    return .missing(fingerprint: record.fingerprint)
                }
                return .key(try SSHPrivateKey(rawEd25519: material), name: record.name)
            } catch KeychainError.unexpectedStatus {
                return .unreadable
            } catch {
                return .missing(fingerprint: record.fingerprint)
            }
        }
    }

    private var displayMenu: some View {
        Menu {
            Picker("Layout", selection: $layoutRaw) {
                Label("Grid", systemImage: "square.grid.2x2").tag(LibraryLayout.grid.rawValue)
                Label("List", systemImage: "list.bullet").tag(LibraryLayout.list.rawValue)
            }
            .pickerStyle(.inline)
            Picker("Sort By", selection: $sortRaw) {
                ForEach(LibrarySortOrder.allCases, id: \.self) { order in
                    Text(order.displayName).tag(order.rawValue)
                }
            }
            .pickerStyle(.inline)
            Section {
                Button {
                    showsSSHKeys = true
                } label: {
                    Label("SSH Keys", systemImage: "key.horizontal")
                }
                .accessibilityIdentifier(AXID.Library.sshKeys)
            }
        } label: {
            Label("View Options", systemImage: "ellipsis")
        }
    }

    private var nearbySection: some View {
        Section {
            ForEach(nearbyHosts) { discovered in
                NearbyRow(
                    host: discovered,
                    onConnect: { connectToNearby(discovered) },
                    onSave: { saveNearby(discovered) }
                )
            }
            if browser.state == .permissionDenied {
                permissionDeniedRow
            }
            if case .failed(let message) = browser.state {
                Label("Could not search for nearby Macs. \(message)", systemImage: "exclamationmark.triangle")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        } header: {
            HStack(spacing: 6) {
                Text("Nearby")
                if browser.state == .searching {
                    ProgressView()
                        .controlSize(.mini)
                }
            }
        }
    }

    private var permissionDeniedRow: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("Local Network access is off", systemImage: "network.slash")
                .font(.subheadline.weight(.semibold))
            Text("Enable Local Network for Poltergeist in Settings to find Macs on this network.")
                .font(.footnote)
                .foregroundStyle(.secondary)
            Button("Open Settings") {
                if let url = URL(string: UIApplication.openSettingsURLString) {
                    UIApplication.shared.open(url)
                }
            }
            .buttonStyle(.borderless)
        }
        .padding(.vertical, 4)
    }

    private func groupSection(_ group: ScreenGroup) -> some View {
        let members = store.screens(in: group.id, sortedBy: sortOrder)
        return Section {
            if members.isEmpty {
                EmptyStateView(
                    systemImage: "rectangle.dashed",
                    title: "No screens here",
                    message: "Move a screen into this group from its menu.",
                    size: .compact
                )
            } else {
                ForEach(members) { screen in
                    screenRow(screen)
                }
            }
        } header: {
            Text(group.name)
        }
    }

    private func screenRow(_ screen: SavedScreen) -> some View {
        Button {
            connect(screen)
        } label: {
            ScreenRow(screen: screen)
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(AXID.Library.screen(screen.name))
        .contextMenu { screenActions(screen) }
        .swipeActions(edge: .leading, allowsFullSwipe: true) {
            if screen.opensTerminalOnTap {
                Button { openTerminal(screen) } label: {
                    Label("Open Terminal", systemImage: "apple.terminal")
                }
                .tint(.accentColor)
            } else {
                Button { connect(screen) } label: {
                    Label("Connect", systemImage: "play.fill")
                }
                .tint(.accentColor)
            }
        }
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            Button { pendingDelete = screen } label: {
                Label("Delete", systemImage: "trash")
            }
            .tint(.red)
            Button { edit(screen) } label: {
                Label("Edit", systemImage: "pencil")
            }
            .tint(.orange)
            Menu {
                Button { duplicate(screen) } label: {
                    Label("Duplicate Without Passwords", systemImage: "plus.square.on.square")
                }
                moveMenu(for: screen)
            } label: {
                Label("More", systemImage: "ellipsis.circle")
            }
        }
    }

    private func moveMenu(for screen: SavedScreen) -> some View {
        Menu {
            Button { move(screen, to: nil) } label: {
                if screen.groupID == nil {
                    Label("No Group", systemImage: "checkmark")
                } else {
                    Text("No Group")
                }
            }
            ForEach(sortedGroups) { group in
                Button { move(screen, to: group.id) } label: {
                    if screen.groupID == group.id {
                        Label(group.name, systemImage: "checkmark")
                    } else {
                        Text(group.name)
                    }
                }
            }
        } label: {
            Label("Move to Group", systemImage: "folder")
        }
    }

    private var groupsMenu: some View {
        Menu {
            Button { beginNewGroup() } label: {
                Label("New Group", systemImage: "folder.badge.plus")
            }
            if !sortedGroups.isEmpty {
                Menu {
                    ForEach(sortedGroups) { group in
                        Button(group.name) { beginRename(group) }
                    }
                } label: {
                    Label("Rename Group", systemImage: "pencil")
                }
                Menu {
                    ForEach(sortedGroups) { group in
                        Button(group.name, role: .destructive) { groupToDelete = group }
                    }
                } label: {
                    Label("Delete Group", systemImage: "trash")
                }
            }
        } label: {
            Label("Groups", systemImage: "folder")
        }
    }

    // MARK: Actions

    private func presentedBinding<T>(_ item: Binding<T?>) -> Binding<Bool> {
        Binding(
            get: { item.wrappedValue != nil },
            set: { isPresented in
                if !isPresented { item.wrappedValue = nil }
            }
        )
    }

    private func nextScreenSortIndex() -> Int {
        (store.screens.map(\.sortIndex).max() ?? -1) + 1
    }

    private func nextGroupSortIndex() -> Int {
        (store.groups.map(\.sortIndex).max() ?? -1) + 1
    }

    private func newScreen() {
        let draft = SavedScreen(name: "", host: "", sortIndex: nextScreenSortIndex())
        editor = EditorTarget(draft: draft, isNew: true)
    }

    private func edit(_ screen: SavedScreen) {
        editor = EditorTarget(draft: screen, isNew: false)
    }

    private func connect(_ screen: SavedScreen) {
        // A terminal-only computer has no screen: tapping it opens the terminal.
        if screen.opensTerminalOnTap {
            openTerminal(screen)
            return
        }
        guard screen.screenEnabled else { return }
        // The library records the connection when the session actually connects (see
        // SessionView's onConnected), not on tap, so failed or cancelled attempts don't count.
        sessionScreen = screen
    }

    private func openTerminal(_ screen: SavedScreen) {
        // Read the latest copy: the trusted key may have been saved by an earlier terminal.
        terminalScreen = store.screens.first { $0.id == screen.id } ?? screen
    }

    private func connectToNearby(_ discovered: DiscoveredHost) {
        // A temporary screen that is not saved in the library.
        let temporary = SavedScreen(name: discovered.name, host: discovered.host, port: discovered.port)
        sessionScreen = temporary
    }

    private func saveNearby(_ discovered: DiscoveredHost) {
        let draft = SavedScreen(
            name: discovered.name,
            host: discovered.host,
            port: discovered.port,
            sortIndex: nextScreenSortIndex()
        )
        editor = EditorTarget(draft: draft, isNew: true)
    }

    private func duplicate(_ screen: SavedScreen) {
        let copy = screen.duplicateSettings(sortIndex: nextScreenSortIndex())
        editor = EditorTarget(draft: copy, isNew: true)
    }

    private func move(_ screen: SavedScreen, to groupID: UUID?) {
        var updated = screen
        updated.groupID = groupID
        store.upsert(updated)
    }

    private func delete(_ screen: SavedScreen) {
        deletionError = nil
        do {
            try credentials.removeAllPasswords(for: screen.id, commit: {
                store.delete(screenID: screen.id)
            })
        } catch CredentialChangeError.commitFailed {
            // The store already shows the write error.
        } catch CredentialChangeError.rollbackFailed {
            store.dismissSaveFailure()
            deletionError = "Couldn’t delete the computer. Check both saved passwords before trying again."
        } catch {
            deletionError = "Couldn’t remove saved passwords. Unlock your device and try deleting again."
        }
    }

    private func beginNewGroup() {
        groupName = ""
        groupPrompt = .new
    }

    private func beginRename(_ group: ScreenGroup) {
        groupName = group.name
        groupPrompt = .rename(group)
    }

    private func commitGroup(_ prompt: GroupPrompt) {
        let trimmed = groupName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        switch prompt {
        case .new:
            store.upsert(ScreenGroup(name: trimmed, sortIndex: nextGroupSortIndex()))
        case .rename(let group):
            var updated = group
            updated.name = trimmed
            store.upsert(updated)
        }
    }
}
