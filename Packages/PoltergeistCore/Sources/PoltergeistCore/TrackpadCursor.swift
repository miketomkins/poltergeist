import Foundation
import CoreGraphics

public struct TrackpadCursor: Equatable, Sendable {
    public var position: CGPoint
    public var bounds: CGSize

    public init(bounds: CGSize) {
        self.bounds = bounds
        self.position = CGPoint(x: bounds.width / 2, y: bounds.height / 2)
    }

    /// Apply the current zoom once. Speed comes from view points per second so neither
    /// zoom nor the number of pan samples changes the gain for a steady swipe.
    /// Omit velocity to use the original fixed sensitivity.
    public mutating func move(byViewDelta delta: CGPoint, displayScale: CGFloat, velocity: CGPoint? = nil) {
        guard displayScale.isFinite, displayScale > 0, delta.x.isFinite, delta.y.isFinite else { return }
        let pixels = CGSize(width: delta.x / displayScale, height: delta.y / displayScale)
        guard let velocity, velocity.x.isFinite, velocity.y.isFinite else {
            move(by: pixels)
            return
        }

        // Prototype thresholds in points/s. Smoothstep joins both plateaus with zero slope.
        let speed = hypot(velocity.x, velocity.y)
        let t = min(1, max(0, (speed - 100) / 800))
        let gain = 0.75 + 1.5 * t * t * (3 - 2 * t)
        move(by: pixels, sensitivity: gain)
    }

    public mutating func move(by delta: CGSize, sensitivity: CGFloat = 1.5) {
        let maxX = max(0, bounds.width - 1)
        let maxY = max(0, bounds.height - 1)
        let x = position.x + delta.width * sensitivity
        let y = position.y + delta.height * sensitivity
        position = CGPoint(x: min(max(x, 0), maxX), y: min(max(y, 0), maxY))
    }
}
