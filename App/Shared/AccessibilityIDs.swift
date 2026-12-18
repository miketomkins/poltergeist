import Foundation

/// Stable accessibility identifiers for UI automation (AXe in the Simulator, XCUITest).
///
/// Identifiers are never spoken by VoiceOver and never shown, so they can stay fixed while
/// labels and copy change. The QA flows in `docs/qa-flows/` tap by these IDs; keep that
/// README's ID table in sync when adding or renaming one.
enum AXID {
    /// Lowercase, hyphen-separated form of a title: "Observe Only" -> "observe-only".
    static func slug(_ text: String) -> String {
        let parts = text.lowercased().split { !($0.isLetter || $0.isNumber) }
        return parts.joined(separator: "-")
    }

    enum Library {
        static let newScreen = "library.new-screen"
        static let groupsMenu = "library.groups"
        static let displayMenu = "library.display"
        static let sshKeys = "library.ssh-keys"
        static func screen(_ name: String) -> String { "screen.\(slug(name))" }
        static func nearby(_ name: String) -> String { "nearby.\(slug(name))" }
        static func saveNearby(_ name: String) -> String { "nearby.\(slug(name)).save" }
    }

    enum Keys {
        static let importFile = "keys.import"
        static let importError = "keys.import.error"
        static let fingerprint = "keys.fingerprint"
        static let sharePublicKey = "keys.share-public-key"
        static let editorError = "keys.editor.error"
        static let usedBy = "keys.used-by"
        static func key(_ name: String) -> String { "keys.key.\(slug(name))" }
    }

    enum Sheet {
        static let close = "sheet.close"
        static let confirm = "sheet.confirm"
    }

    static func field(_ title: String) -> String { "field.\(slug(title))" }
    static func picker(_ title: String) -> String { "picker.\(slug(title))" }
    static func toggle(_ title: String) -> String { "toggle.\(slug(title))" }
    static func action(_ title: String) -> String { "action.\(slug(title))" }

    enum Session {
        static let transportContinue = "transport.continue"
        static let transportCancel = "transport.cancel"
        static let connectingCancel = "session.connecting.cancel"
        static let endedClose = "session.ended.close"
        static let endedRetry = "session.ended.retry"
    }

    enum Terminal {
        static let view = "terminal.view"
        static let close = "terminal.close"
        static let status = "terminal.status"
        static let reconnect = "terminal.reconnect"
        static let ctrl = "terminal.ctrl"
        static let hideKeyboard = "terminal.hide-keyboard"
        static func key(_ name: String) -> String { "terminal.key.\(slug(name))" }
    }

    enum Ring {
        static let moveHandle = "ring.move"
        static let closeModifiers = "ring.modifiers.close"
        static let shortcuts = "ring.shortcuts"
        static let options = "ring.options"
        static let keyboard = "ring.keyboard"
        static let modifiers = "ring.modifiers"
        static func modifier(_ name: String) -> String { "ring.modifier.\(slug(name))" }
        static func key(_ name: String) -> String { "ring.key.\(slug(name))" }
    }

    enum Toolbar {
        static let keyboard = "toolbar.keyboard"
        static let paste = "toolbar.paste"
        static let options = "toolbar.options"
        static func modifier(_ name: String) -> String { "toolbar.modifier.\(slug(name))" }
        static func key(_ name: String) -> String { "toolbar.key.\(slug(name))" }
    }
}
