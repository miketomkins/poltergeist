import Foundation
import CoreGraphics

/// Common macOS shortcuts offered from the session's Shortcuts menu.
public enum SystemShortcut: String, CaseIterable, Sendable {
    case spotlight
    case appSwitcher
    case missionControl
    case appExpose
    case showDesktop
    case screenshot
    case forceQuit
    case lockScreen

    public var title: String {
        switch self {
        case .spotlight: return "Spotlight"
        case .appSwitcher: return "Switch Apps"
        case .missionControl: return "Mission Control"
        case .appExpose: return "App Windows"
        case .showDesktop: return "Show Desktop"
        case .screenshot: return "Screenshot Area"
        case .forceQuit: return "Force Quit"
        case .lockScreen: return "Lock Screen"
        }
    }

    public var systemImage: String {
        switch self {
        case .spotlight: return "magnifyingglass"
        case .appSwitcher: return "square.stack"
        case .missionControl: return "rectangle.3.group"
        case .appExpose: return "macwindow.on.rectangle"
        case .showDesktop: return "menubar.dock.rectangle"
        case .screenshot: return "camera.viewfinder"
        case .forceQuit: return "exclamationmark.octagon"
        case .lockScreen: return "lock"
        }
    }

    /// Modifiers held while the key is tapped, in the order macOS shows them.
    public var modifiers: [ModifierKey] {
        switch self {
        case .spotlight, .appSwitcher, .showDesktop: return [.command]
        case .missionControl, .appExpose: return [.control]
        case .screenshot: return [.shift, .command]
        case .forceQuit: return [.option, .command]
        case .lockScreen: return [.control, .command]
        }
    }

    public var keysym: UInt32 {
        switch self {
        case .spotlight: return 0x0020           // space
        case .appSwitcher: return X11Keysym.tab
        case .missionControl: return 0xFF52      // up arrow
        case .appExpose: return 0xFF54           // down arrow
        case .showDesktop: return 0xFFC0         // F3
        case .screenshot: return 0x0034          // 4
        case .forceQuit: return X11Keysym.escape
        case .lockScreen: return 0x0071          // q
        }
    }

    /// Shortcut as macOS writes it, for example "⌥⌘esc".
    public var keyLabel: String {
        let key: String
        switch self {
        case .spotlight: key = "space"
        case .appSwitcher: key = "tab"
        case .missionControl: key = "\u{2191}"
        case .appExpose: key = "\u{2193}"
        case .showDesktop: key = "F3"
        case .screenshot: key = "4"
        case .forceQuit: key = "esc"
        case .lockScreen: key = "Q"
        }
        let order: [ModifierKey] = [.control, .option, .shift, .command]
        return order.filter(modifiers.contains).map(\.symbol).joined() + key
    }
}

/// Where the floating ring sits, as a fraction of the session view so it survives rotation
/// and different screen sizes. Persisted as "x,y" in user defaults.
public struct RingPlacement: Equatable, Sendable {
    public static let storageKey = "session.ringPlacement"

    public let x: CGFloat
    public let y: CGFloat

    public init(x: CGFloat, y: CGFloat) {
        self.x = min(max(x, 0), 1)
        self.y = min(max(y, 0), 1)
    }

    public init?(storage: String) {
        let parts = storage.split(separator: ",")
        guard parts.count == 2,
              let x = Double(parts[0]), let y = Double(parts[1]),
              x.isFinite, y.isFinite else { return nil }
        self.init(x: CGFloat(x), y: CGFloat(y))
    }

    public init(point: CGPoint, in size: CGSize) {
        self.init(x: size.width > 0 ? point.x / size.width : 1,
                  y: size.height > 0 ? point.y / size.height : 1)
    }

    public var storageValue: String {
        "\(Double(x)),\(Double(y))"
    }

    /// The centre point in a view of this size, kept `margin` points away from every edge.
    public func point(in size: CGSize, margin: CGFloat) -> CGPoint {
        let maxX = max(margin, size.width - margin)
        let maxY = max(margin, size.height - margin)
        return CGPoint(x: min(max(x * size.width, margin), maxX),
                       y: min(max(y * size.height, margin), maxY))
    }
}
