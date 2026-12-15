import CoreGraphics

/// Local presentation only. Neither the negotiated dimensions nor input coordinates change.
public struct AdaptiveResolution {
    public enum Decision: Equatable {
        case full
        case reduced(width: Int, height: Int)
        case coalesce
    }

    public static let idleDelay: Double = 0.20

    private var source = CGSize.zero
    private var lastMotion: Double?
    private var consecutive = 0
    private var lastSample: Double?

    public init() {}

    /// A dirty rectangle is a union of regions. Its area estimates pressure, not network throughput.
    /// Only sustained, large updates on desktops above 1080p justify the local sampling work.
    public mutating func update(size: CGSize, dirty: CGRect, at now: Double) -> Decision {
        guard now.isFinite, size.width.isFinite, size.height.isFinite,
              (1...65535).contains(size.width), (1...65535).contains(size.height),
              size.width * size.height > 1920 * 1080 else {
            self = Self()
            return .full
        }
        if source != size || now < (lastMotion ?? now) {
            self = Self()
            source = size
        }
        let area = dirty.intersection(CGRect(origin: .zero, size: size))
        let motion = !area.isEmpty && area.width * area.height >= size.width * size.height * 0.04
        if motion {
            if let previous = lastMotion, now - previous <= 0.12 {
                consecutive = min(4, consecutive + 1)
            } else {
                consecutive = 1
                lastSample = nil
            }
            lastMotion = now
        }
        guard consecutive == 4, let lastMotion, now - lastMotion < Self.idleDelay else {
            lastSample = nil
            return .full
        }
        // Never let cursor blinks or the final small dirty region keep the screen soft.
        if let lastSample, now - lastSample < 1.0 / 30 { return .coalesce }
        lastSample = now
        // Preserve the complete desktop, including both monitors. A uniform scale keeps
        // normalized contentsRect coordinates valid. Bound each local frame to 2 MP.
        let scale = min(0.5, (2_000_000 / (size.width * size.height)).squareRoot(),
                        3072 / max(size.width, size.height))
        return .reduced(width: max(1, Int(size.width * scale)),
                        height: max(1, Int(size.height * scale)))
    }

    public func timeUntilFull(at now: Double) -> Double {
        guard let lastMotion, lastSample != nil else { return 0 }
        return max(0, Self.idleDelay - (now - lastMotion))
    }
}
