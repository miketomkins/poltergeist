import SwiftUI
import UIKit
import PoltergeistCore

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

    @State private var browser = BonjourBrowser()
    @State private var editor: EditorTarget?
    @State private var sessionScreen: SavedScreen?
    @State private var pendingDelete: SavedScreen?
    @State private var groupPrompt: GroupPrompt?
    @State private var groupName = ""
    @State private var groupToDelete: ScreenGroup?
    @State private var showsSetupHelp = false

    @Environment(\.scenePhase) private var scenePhase

    // MARK: Derived data

    private var sortedGroups: [ScreenGroup] {
        store.groups.sorted {
            if $0.sortIndex != $1.sortIndex { return $0.sortIndex < $1.sortIndex }
            return $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
        }
    }

    private var ungroupedScreens: [SavedScreen] {
        store.screens(in: nil)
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
                if showsEmptyState {
                    emptyState
                } else {
                    libraryList
                }
            }
            .navigationTitle("Poltergeist")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    groupsMenu
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        newScreen()
                    } label: {
                        Label("New Screen", systemImage: "plus")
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
                draft: target.draft,
                isNew: target.isNew
            )
        }
        .sheet(isPresented: $showsSetupHelp) {
            ScreenSharingHelpView()
        }
        .fullScreenCover(item: $sessionScreen) { screen in
            SessionView(screen: screen, credentials: credentials, onClose: {
                sessionScreen = nil
            })
        }
        .onAppear { browser.start() }
        .onDisappear { browser.stop() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active && sessionScreen == nil {
                browser.start()
            }
        }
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
        let members = store.screens(in: group.id)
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
        .contextMenu {
            Button { connect(screen) } label: {
                Label("Connect", systemImage: "play.fill")
            }
            Button { edit(screen) } label: {
                Label("Edit", systemImage: "pencil")
            }
            Button { duplicate(screen) } label: {
                Label("Duplicate", systemImage: "plus.square.on.square")
            }
            moveMenu(for: screen)
            Button(role: .destructive) { pendingDelete = screen } label: {
                Label("Delete", systemImage: "trash")
            }
        }
        .swipeActions(edge: .leading, allowsFullSwipe: true) {
            Button { connect(screen) } label: {
                Label("Connect", systemImage: "play.fill")
            }
            .tint(.accentColor)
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
                    Label("Duplicate", systemImage: "plus.square.on.square")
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
        if store.screens.contains(where: { $0.id == screen.id }) {
            store.markConnected(screenID: screen.id)
        }
        sessionScreen = screen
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
        var copy = screen
        copy.id = UUID()
        copy.name = screen.name + " Copy"
        copy.lastConnectedAt = nil
        copy.sortIndex = nextScreenSortIndex()
        if let stored = try? credentials.password(for: screen.id) {
            _ = try? credentials.setPassword(stored, for: copy.id)
        }
        store.upsert(copy)
    }

    private func move(_ screen: SavedScreen, to groupID: UUID?) {
        var updated = screen
        updated.groupID = groupID
        store.upsert(updated)
    }

    private func delete(_ screen: SavedScreen) {
        store.delete(screenID: screen.id)
        _ = try? credentials.setPassword(nil, for: screen.id)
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
