import Foundation

/// Converts incremental view-point translations into signed RFB wheel counts.
/// Only a new begin can arm input after cancellation (pinch, pan, or loss of control).
public struct WheelScroll: Sendable {
    public struct Steps: Equatable, Sendable {
        public let dx: Int
        public let dy: Int
        public var isEmpty: Bool { dx == 0 && dy == 0 }

        public init(dx: Int = 0, dy: Int = 0) {
            self.dx = dx
            self.dy = dy
        }
    }

    private struct Axis: Sendable {
        var remainder: CGFloat = 0
        var direction = 0
        var stepped = false

        mutating func move(_ delta: CGFloat, step: CGFloat) -> Int {
            guard delta != 0 else { return 0 }
            let sign = delta > 0 ? 1 : -1
            if direction != sign {
                // A reversal must not have to pay back travel in the old direction.
                direction = sign
                remainder = 0
                stepped = false
            }
            // Bound a single callback's work even for a discontinuity in the recognizer.
            // Accumulate points before division so 12 one-point samples equal a single step.
            remainder += min(step * 16, abs(delta))
            let count = Int(min(16, remainder / step))
            remainder -= CGFloat(count) * step
            if count > 0 { stepped = true }
            return direction * count
        }

        func flick(_ velocity: CGFloat) -> Int {
            // Reject release jitter, including a fast estimate opposing the last movement.
            guard stepped, velocity * CGFloat(direction) > 0 else { return 0 }
            return direction * Int(min(4, abs(velocity) / 500))
        }
    }

    private let pointsPerStep: CGFloat
    private var x = Axis()
    private var y = Axis()
    private var dragging = false
    private var budget = Steps()
    private var emitted = Steps()
    private var elapsed: TimeInterval = 0

    public init(pointsPerStep: CGFloat = 16) {
        self.pointsPerStep = pointsPerStep.isFinite && pointsPerStep > 0 ? pointsPerStep : 16
    }

    public var isCoasting: Bool { emitted != budget }

    public mutating func begin() {
        cancel()
        dragging = true
    }

    public mutating func move(by delta: CGPoint) -> Steps {
        guard dragging, delta.x.isFinite, delta.y.isFinite else {
            cancel()
            return Steps()
        }
        return Steps(dx: x.move(delta.x, step: pointsPerStep), dy: y.move(delta.y, step: pointsPerStep))
    }

    /// Release velocity is in view points per second. Use zero for hardware wheels
    /// that already receive their own inertia from the system.
    public mutating func end(velocity: CGPoint) {
        guard dragging else { return }
        dragging = false
        guard velocity.x.isFinite, velocity.y.isFinite else { return }
        budget = Steps(dx: x.flick(velocity.x), dy: y.flick(velocity.y))
    }

    /// Sample a quadratic ease-out by elapsed seconds. Calculating the cumulative
    /// count avoids losing sub-step motion at 120 Hz or adding steps at 60 Hz.
    public mutating func advance(by seconds: TimeInterval) -> Steps {
        guard isCoasting else { return Steps() }
        guard seconds.isFinite, seconds >= 0, seconds <= 0.1 else {
            cancel() // Never replay a backlog after suspension.
            return Steps()
        }
        elapsed += seconds
        let remaining = max(0, 1 - elapsed / 0.180)
        let progress = 1 - remaining * remaining
        let total = Steps(dx: Int((Double(budget.dx) * progress).rounded()),
                          dy: Int((Double(budget.dy) * progress).rounded()))
        defer { emitted = total }
        return Steps(dx: total.dx - emitted.dx, dy: total.dy - emitted.dy)
    }

    public mutating func cancel() {
        self = WheelScroll(pointsPerStep: pointsPerStep)
    }
}
