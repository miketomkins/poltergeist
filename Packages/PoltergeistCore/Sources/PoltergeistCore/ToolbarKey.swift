import Foundation

public enum ToolbarKey: String, CaseIterable, Sendable {
    case escape, tab, up, down, left, right, home, end, pageUp, pageDown, forwardDelete
    case f1, f2, f3, f4, f5, f6, f7, f8, f9, f10, f11, f12

    public var keysym: UInt32 {
        switch self {
        case .escape: return 0xFF1B
        case .tab: return 0xFF09
        case .left: return 0xFF51
        case .up: return 0xFF52
        case .right: return 0xFF53
        case .down: return 0xFF54
        case .home: return 0xFF50
        case .end: return 0xFF57
        case .pageUp: return 0xFF55
        case .pageDown: return 0xFF56
        case .forwardDelete: return 0xFFFF
        case .f1: return 0xFFBE
        case .f2: return 0xFFBF
        case .f3: return 0xFFC0
        case .f4: return 0xFFC1
        case .f5: return 0xFFC2
        case .f6: return 0xFFC3
        case .f7: return 0xFFC4
        case .f8: return 0xFFC5
        case .f9: return 0xFFC6
        case .f10: return 0xFFC7
        case .f11: return 0xFFC8
        case .f12: return 0xFFC9
        }
    }

    public var label: String {
        switch self {
        case .escape: return "esc"
        case .tab: return "tab"
        case .up: return "up"
        case .down: return "down"
        case .left: return "left"
        case .right: return "right"
        case .home: return "home"
        case .end: return "end"
        case .pageUp: return "pgup"
        case .pageDown: return "pgdn"
        case .forwardDelete: return "del"
        case .f1: return "F1"
        case .f2: return "F2"
        case .f3: return "F3"
        case .f4: return "F4"
        case .f5: return "F5"
        case .f6: return "F6"
        case .f7: return "F7"
        case .f8: return "F8"
        case .f9: return "F9"
        case .f10: return "F10"
        case .f11: return "F11"
        case .f12: return "F12"
        }
    }

    public var systemImage: String? {
        switch self {
        case .up: return "arrow.up"
        case .down: return "arrow.down"
        case .left: return "arrow.left"
        case .right: return "arrow.right"
        default: return nil
        }
    }
}
