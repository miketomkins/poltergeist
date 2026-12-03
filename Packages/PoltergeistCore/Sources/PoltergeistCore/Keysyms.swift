import Foundation

public enum X11Keysym {
    public static let backspace: UInt32 = 0xFF08
    public static let returnKey: UInt32 = 0xFF0D
    public static let escape: UInt32 = 0xFF1B
    public static let tab: UInt32 = 0xFF09
    public static let forwardDelete: UInt32 = 0xFFFF

    /// Maps a character to an X11 keysym, or nil when it has no sensible mapping
    /// (for example multi-scalar grapheme clusters and non-printing control characters).
    public static func keysym(for character: Character) -> UInt32? {
        if character == "\n" || character == "\r" || character == "\r\n" {
            return returnKey
        }
        let scalars = Array(character.unicodeScalars)
        guard scalars.count == 1 else { return nil }
        let value = scalars[0].value

        switch value {
        case 0x09: return tab
        case 0x08: return backspace
        case 0x1B: return escape
        case 0x7F: return forwardDelete
        case 0x20...0x7E: return value
        case 0xA0...0xFF: return value
        case 0x00...0x1F, 0x80...0x9F: return nil
        default: return 0x0100_0000 + value
        }
    }
}
