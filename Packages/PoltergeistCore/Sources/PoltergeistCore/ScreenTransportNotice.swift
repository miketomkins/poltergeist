import Foundation

/// Remembers seeing the transport notice for this process only. This grants
/// no identity trust and never replaces address checks or authentication.
public struct ScreenTransportNotice {
    private struct Endpoint: Equatable {
        let host: String
        let port: Int
        init(_ screen: SavedScreen) {
            host = screen.host
            port = screen.port
        }
    }

    private var seen: [UUID: Endpoint] = [:]

    public init() {}

    public func requiresNotice(for screen: SavedScreen, saved: Bool) -> Bool {
        !saved || seen[screen.id] != Endpoint(screen)
    }

    public mutating func acknowledge(_ screen: SavedScreen, saved: Bool) {
        if saved { seen[screen.id] = Endpoint(screen) }
    }
}
