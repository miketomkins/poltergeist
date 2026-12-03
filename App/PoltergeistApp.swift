import SwiftUI
import PoltergeistCore

@main
@MainActor
struct PoltergeistApp: App {
    @State private var store = LibraryStore()
    private let credentials = KeychainCredentialStore()

    var body: some Scene {
        WindowGroup {
            LibraryView(store: store, credentials: credentials)
        }
    }
}
