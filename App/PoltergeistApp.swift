import SwiftUI
import PoltergeistCore

@main
@MainActor
struct PoltergeistApp: App {
    @State private var store = LibraryStore()
    private let credentials = KeychainCredentialStore()

    init() {
        // Passwords saved by older builds move to the this-device-only Keychain class.
        credentials.migrateAccessibility()
    }

    var body: some Scene {
        WindowGroup {
            LibraryView(store: store, credentials: credentials)
        }
    }
}
