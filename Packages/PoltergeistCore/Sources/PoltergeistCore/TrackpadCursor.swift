import Foundation
import CoreGraphics

public struct TrackpadCursor: Equatable, Sendable {
    public var position: CGPoint
    public var bounds: CGSize

    public init(bounds: CGSize) {
        self.bounds = bounds
        self.position = CGPoint(x: bounds.width / 2, y: bounds.height / 2)
    }

    public mutating func move(by delta: CGSize, sensitivity: CGFloat = 1.5) {
        let maxX = max(0, bounds.width - 1)
        let maxY = max(0, bounds.height - 1)
        let x = position.x + delta.width * sensitivity
        let y = position.y + delta.height * sensitivity
        position = CGPoint(x: min(max(x, 0), maxX), y: min(max(y, 0), maxY))
    }
}
