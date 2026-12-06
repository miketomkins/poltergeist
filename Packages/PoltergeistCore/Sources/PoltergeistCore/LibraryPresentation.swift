import Foundation

/// How the library lists its screens. Raw values are persisted in user defaults.
public enum LibraryLayout: String, CaseIterable, Sendable {
    case grid
    case list

    public static let storageKey = "library.layout"
}

/// Order of screens inside each library section. Raw values are persisted in user defaults.
public enum LibrarySortOrder: String, CaseIterable, Sendable {
    case name
    case lastConnected
    case connectionCount
    case custom

    public static let storageKey = "library.sortOrder"

    public var displayName: String {
        switch self {
        case .name: return "Name"
        case .lastConnected: return "Last Connected"
        case .connectionCount: return "Connection Count"
        case .custom: return "Custom Order"
        }
    }

    public func sorted(_ screens: [SavedScreen]) -> [SavedScreen] {
        screens.sorted { lhs, rhs in
            switch self {
            case .name:
                break
            case .lastConnected:
                switch (lhs.lastConnectedAt, rhs.lastConnectedAt) {
                case let (l?, r?) where l != r: return l > r
                case (.some, nil): return true
                case (nil, .some): return false
                default: break
                }
            case .connectionCount:
                if lhs.connectionCount != rhs.connectionCount {
                    return lhs.connectionCount > rhs.connectionCount
                }
            case .custom:
                if lhs.sortIndex != rhs.sortIndex {
                    return lhs.sortIndex < rhs.sortIndex
                }
            }
            return Self.nameAscending(lhs, rhs)
        }
    }

    private static func nameAscending(_ lhs: SavedScreen, _ rhs: SavedScreen) -> Bool {
        let order = lhs.name.localizedCaseInsensitiveCompare(rhs.name)
        if order != .orderedSame { return order == .orderedAscending }
        return lhs.id.uuidString < rhs.id.uuidString
    }
}
