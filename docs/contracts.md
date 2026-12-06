# Poltergeist module contracts

Three areas, three owners. Do not edit files outside your area. Code against these signatures exactly.
Targets: iOS 17 / iPadOS 17, Swift 5.10+ (Swift 5 language mode), SwiftUI, Observation framework.
Nobody can compile on the build machine (Linux, no Swift toolchain). CI on a macOS runner is the first compile.
So: be conservative, avoid exotic APIs, double check every signature you call, no placeholder or TODO stubs.
Never use em dashes in comments, docs or UI strings.

## Area A: Packages/PoltergeistCore (Swift package, product `PoltergeistCore`)

Pure Foundation + CoreGraphics + Security + Observation. No UIKit, no SwiftUI. platforms: iOS 17, macOS 14.
Has a test target `PoltergeistCoreTests` (XCTest) that passes with `swift test` on macOS.

```swift
public enum RemoteOS: String, Codable, CaseIterable, Sendable { case mac, windows, linux, raspberryPi
    public var displayName: String { get } }
public enum ControlMode: String, Codable, CaseIterable, Sendable { case touch, trackpad }

public struct SavedScreen: Identifiable, Codable, Hashable, Sendable {
    public var id: UUID
    public var name: String
    public var host: String          // IP, hostname or Tailscale MagicDNS name
    public var port: Int             // default 5900
    public var os: RemoteOS          // default .mac
    public var username: String      // empty for plain VNC password auth
    public var groupID: UUID?
    public var controlMode: ControlMode   // default .touch
    public var observeOnly: Bool          // default false
    public var lastConnectedAt: Date?
    public var sortIndex: Int
    public init(id: UUID = UUID(), name: String, host: String, port: Int = 5900, os: RemoteOS = .mac,
                username: String = "", groupID: UUID? = nil, controlMode: ControlMode = .touch,
                observeOnly: Bool = false, lastConnectedAt: Date? = nil, sortIndex: Int = 0)
}
public struct ScreenGroup: Identifiable, Codable, Hashable, Sendable {
    public var id: UUID; public var name: String; public var sortIndex: Int
    public init(id: UUID = UUID(), name: String, sortIndex: Int = 0)
}

@MainActor @Observable public final class LibraryStore {
    public private(set) var screens: [SavedScreen]
    public private(set) var groups: [ScreenGroup]
    public init(fileURL: URL? = nil)            // nil = Application Support/Poltergeist/library.json; loads on init; corrupt file = start empty, keep a .bak
    public func upsert(_ screen: SavedScreen)   // insert or replace by id, then save (atomic write)
    public func delete(screenID: UUID)
    public func upsert(_ group: ScreenGroup)
    public func delete(groupID: UUID)           // screens in it become ungrouped
    public func markConnected(screenID: UUID, at date: Date = Date())
    public func screens(in groupID: UUID?) -> [SavedScreen]   // sorted by sortIndex then name
}

public protocol CredentialStore: Sendable {
    func password(for screenID: UUID) throws -> String?
    func setPassword(_ password: String?, for screenID: UUID) throws   // nil deletes
}
public final class KeychainCredentialStore: CredentialStore { public init(service: String = "com.miketomkins.poltergeist") }
public final class InMemoryCredentialStore: CredentialStore { public init() }   // for tests and previews

public enum X11Keysym {                         // values per X11 keysymdef.h
    public static func keysym(for character: Character) -> UInt32?   // Latin-1 direct, other Unicode = 0x01000000 + scalar, "\n" = Return, "\t" = Tab
    public static let backspace: UInt32, returnKey: UInt32, escape: UInt32, tab: UInt32, forwardDelete: UInt32
}
public enum ToolbarKey: String, CaseIterable, Sendable {
    case escape, tab, up, down, left, right, home, end, pageUp, pageDown, forwardDelete,
         f1, f2, f3, f4, f5, f6, f7, f8, f9, f10, f11, f12
    public var keysym: UInt32 { get }
    public var label: String { get }            // short label, e.g. "esc", "F5"
    public var systemImage: String? { get }     // SF Symbol name where one fits (arrows), else nil
}
public enum ModifierKey: String, CaseIterable, Sendable { case shift, control, option, command
    public var keysym: UInt32 { get }           // Shift_L, Control_L, Alt_L (option), Super_L (command): the mapping macOS Screen Sharing expects
    public var symbol: String { get } }         // "⇧" "⌃" "⌥" "⌘"
public struct ModifierState: Equatable, Sendable {
    public enum Latch: Sendable { case off, once, locked }
    public init()
    public func latch(for key: ModifierKey) -> Latch
    public mutating func tap(_ key: ModifierKey)      // off -> once -> locked -> off
    public var active: [ModifierKey] { get }          // once or locked, in CaseIterable order
    public mutating func consumeOnce()                // once -> off, locked stays
}

public struct ViewportTransform: Equatable, Sendable {
    public var framebufferSize: CGSize
    public var viewSize: CGSize
    public private(set) var zoom: CGFloat             // 1 = aspect fit; clamped 1...8
    public private(set) var offset: CGPoint           // pan in view points, clamped so content covers the view where it can
    public init(framebufferSize: CGSize, viewSize: CGSize)
    public var displayRect: CGRect { get }            // where the framebuffer is drawn, in view coordinates
    public func framebufferPoint(forViewPoint p: CGPoint) -> CGPoint   // clamped to 0..<size, in framebuffer pixels
    public func viewPoint(forFramebufferPoint p: CGPoint) -> CGPoint
    public mutating func pan(by delta: CGSize)
    public mutating func zoom(by scale: CGFloat, around anchor: CGPoint)   // anchor in view coords stays fixed
    public mutating func reset()
}
public struct TrackpadCursor: Equatable, Sendable {
    public var position: CGPoint                      // framebuffer pixels
    public var bounds: CGSize
    public init(bounds: CGSize)                       // starts centred
    public mutating func move(by delta: CGSize, sensitivity: CGFloat = 1.5)   // clamped
}
```

## Area B: App/Session (app target sources)

Depends on PoltergeistCore and RoyalVNCKit (from the fork github.com/miketomkins/royalvnc, pinned at revision 090b96eddeee183e9fec293c5cd881d302a4349d;
read-only reference checkout at /home/claude/ref/royalvnc, read USAGE.md and Sources/RoyalVNCKit/SDK first).
RoyalVNCKit is wrapped behind `RemoteSession` so the engine can be replaced later. Nothing outside App/Session imports RoyalVNCKit.

```swift
struct SessionView: View {
    init(screen: SavedScreen, credentials: CredentialStore, onClose: @escaping () -> Void)
}
```
That one view is the whole public surface. Inside it: connecting / failed / connected states, the credential prompt
(with "save password" toggle writing to the CredentialStore), the framebuffer UIView, gestures for Touch Mode and
Trackpad Mode, on-screen keyboard, hardware keyboard, docked toolbar with modifier keys and ToolbarKey buttons,
clipboard send and receive (plain text), observe-only, disconnect.

## Area C: App shell (everything else under App/, plus project.yml, .github/, README.md, .gitignore)

`PoltergeistApp` (@main), Library (sections: Nearby via Bonjour `_rfb._tcp`, then groups, then ungrouped saved screens),
connection editor sheet, context menus, empty states, Local Network permission-denied state.
Presents `SessionView(screen:credentials:onClose:)` in a fullScreenCover. Calls `LibraryStore.markConnected` on open.
XcodeGen `project.yml`: app target `Poltergeist`, bundle id `com.miketomkins.poltergeist`, iOS 17, iPhone + iPad,
sources `App/`, local package `Packages/PoltergeistCore`, remote package RoyalVNCKit pinned by revision above.
