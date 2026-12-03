import Foundation

public enum ModifierKey: String, CaseIterable, Sendable {
    case shift
    case control
    case option
    case command

    public var keysym: UInt32 {
        switch self {
        case .shift: return 0xFFE1
        case .control: return 0xFFE3
        case .option: return 0xFFE9
        case .command: return 0xFFEB
        }
    }

    public var symbol: String {
        switch self {
        case .shift: return "\u{21E7}"
        case .control: return "\u{2303}"
        case .option: return "\u{2325}"
        case .command: return "\u{2318}"
        }
    }
}

public struct ModifierState: Equatable, Sendable {
    public enum Latch: Sendable {
        case off
        case once
        case locked
    }

    // Only non-off latches are stored so that equality is structural.
    private var latches: [ModifierKey: Latch] = [:]

    public init() {}

    public func latch(for key: ModifierKey) -> Latch {
        return latches[key] ?? .off
    }

    public mutating func tap(_ key: ModifierKey) {
        switch latch(for: key) {
        case .off:
            latches[key] = .once
        case .once:
            latches[key] = .locked
        case .locked:
            latches.removeValue(forKey: key)
        }
    }

    public var active: [ModifierKey] {
        return ModifierKey.allCases.filter { latch(for: $0) != .off }
    }

    public mutating func consumeOnce() {
        for key in ModifierKey.allCases where latch(for: key) == .once {
            latches.removeValue(forKey: key)
        }
    }
}
