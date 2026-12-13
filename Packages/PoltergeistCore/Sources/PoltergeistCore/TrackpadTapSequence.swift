/// The first recognized tap presses immediately. Only the release waits for a
/// possible drag. Every path that owns a button must pair it with exactly one up.
public struct TrackpadTapSequence: Sendable {
    private enum State: Sendable { case idle, pressed, secondContact, dragging }
    private var state = State.idle

    public init() {}

    public enum TapAction: Equatable, Sendable {
        case press, releaseThenClick, ignore
    }

    public mutating func tapped() -> TapAction {
        switch state {
        case .idle:
            state = .pressed
            return .press
        case .pressed, .secondContact:
            state = .idle
            return .releaseThenClick
        case .dragging:
            return .ignore
        }
    }

    public mutating func secondContactBegan() {
        if state == .pressed { state = .secondContact }
    }

    public mutating func panBegan() {
        if state == .secondContact { state = .dragging }
    }

    /// A stale timeout cannot interrupt a live second contact or drag.
    public mutating func timeout() -> Bool {
        guard state == .pressed else { return false }
        return finish()
    }

    public var awaitingGesture: Bool { state == .secondContact }
    public var isDragging: Bool { state == .dragging }

    /// Returns true exactly once if the caller owes the server a button release.
    public mutating func finish() -> Bool {
        defer { state = .idle }
        return state != .idle
    }
}
