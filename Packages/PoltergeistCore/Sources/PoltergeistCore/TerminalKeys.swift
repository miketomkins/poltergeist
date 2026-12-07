import Foundation

/// Keys on the terminal's accessory bar and the bytes they send.
///
/// Ctrl is not here: it is a sticky modifier handed to the terminal view, which applies it to
/// the next typed key (`TerminalControl.byte(for:)` documents the mapping it must produce).
public enum TerminalKey: String, CaseIterable, Sendable {
    case escape
    case tab
    case up
    case down
    case left
    case right
    case pipe
    case tilde
    case slash

    /// Order on the bar, after esc and ctrl.
    public static let barOrder: [TerminalKey] = [.tab, .up, .down, .left, .right, .pipe, .tilde, .slash]

    /// Label shown on the key.
    public var title: String {
        switch self {
        case .escape: return "esc"
        case .tab: return "tab"
        case .up: return "↑"
        case .down: return "↓"
        case .left: return "←"
        case .right: return "→"
        case .pipe: return "|"
        case .tilde: return "~"
        case .slash: return "/"
        }
    }

    /// Spoken name for VoiceOver and the accessibility identifier.
    public var accessibilityName: String {
        switch self {
        case .escape: return "Escape"
        case .tab: return "Tab"
        case .up: return "Up Arrow"
        case .down: return "Down Arrow"
        case .left: return "Left Arrow"
        case .right: return "Right Arrow"
        case .pipe: return "Pipe"
        case .tilde: return "Tilde"
        case .slash: return "Slash"
        }
    }

    /// Arrow keys repeat while held.
    public var repeats: Bool {
        switch self {
        case .up, .down, .left, .right: return true
        default: return false
        }
    }

    /// Bytes to send. Arrows follow the cursor-key mode the remote program asked for
    /// (DECCKM): `ESC [ A` normally, `ESC O A` in application mode (vim, less, tmux).
    public func bytes(applicationCursor: Bool = false) -> [UInt8] {
        let esc: UInt8 = 0x1b
        let arrowIntro: UInt8 = applicationCursor ? UInt8(ascii: "O") : UInt8(ascii: "[")
        switch self {
        case .escape: return [esc]
        case .tab: return [0x09]
        case .up: return [esc, arrowIntro, UInt8(ascii: "A")]
        case .down: return [esc, arrowIntro, UInt8(ascii: "B")]
        case .right: return [esc, arrowIntro, UInt8(ascii: "C")]
        case .left: return [esc, arrowIntro, UInt8(ascii: "D")]
        case .pipe: return [UInt8(ascii: "|")]
        case .tilde: return [UInt8(ascii: "~")]
        case .slash: return [UInt8(ascii: "/")]
        }
    }
}

/// The Ctrl mapping a terminal applies to the next key while Ctrl is held or armed.
public enum TerminalControl {
    /// `letter & 0x1f` for letters (either case) and the usual punctuation controls
    /// (`@ [ \ ] ^ _`, space = NUL, `?` = DEL); nil for keys Ctrl doesn't change.
    public static func byte(for character: Character) -> UInt8? {
        guard let ascii = character.asciiValue else { return nil }
        switch character {
        case "a"..."z", "A"..."Z", "@", "[", "\\", "]", "^", "_":
            return ascii & 0x1f
        case " ":
            return 0x00
        case "?":
            return 0x7f
        default:
            return nil
        }
    }
}
