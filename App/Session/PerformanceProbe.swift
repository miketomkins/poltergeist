import UIKit

/// Development benchmark for one isolated synthetic session. No host, text, image,
/// location or key data enters the probe. All intervals use CACurrentMediaTime.
@MainActor
final class PerformanceProbe: NSObject {
    private nonisolated static let enabled = ProcessInfo.processInfo.environment["PG_PERF"] == "synthetic"

    /// The decoder calls from its own queue. A callback is a region, not a complete frame.
    private final class Regions: @unchecked Sendable {
        private let lock = NSLock()
        struct Sample {
            var count = 0
            var pixels = 0
            var width = 0
            var height = 0
            var resized = false
        }

        private var sample = Sample()

        func increment(pixels: Int, width: Int, height: Int) {
            lock.lock()
            defer { lock.unlock() }
            if sample.count > 0 && (width != sample.width || height != sample.height) {
                sample.resized = true
            }
            sample.count += 1
            sample.pixels += pixels
            sample.width = width
            sample.height = height
        }

        func drain() -> Sample {
            lock.lock()
            defer { lock.unlock() }
            let value = sample
            sample = Sample()
            return value
        }
    }

    private nonisolated static let regions = Regions()
    private static var active: PerformanceProbe?
    private var link: CADisplayLink?
    private var windowStart = CACurrentMediaTime()
    private var previousTick: CFTimeInterval?
    private var drawStart: CFTimeInterval?
    private var drawCosts = [Double]()
    private var pendingDraw = false
    private var opportunities = 0
    private var stalls = 0
    private var up: CFTimeInterval?
    private var acknowledgment: Double?
    private var dispatch: Double?
    private var release: Double?

    nonisolated static func incoming(width: UInt16, height: UInt16,
                                     framebufferWidth: @autoclosure () -> Int,
                                     framebufferHeight: @autoclosure () -> Int) {
        guard enabled else { return }
        regions.increment(pixels: Int(width) * Int(height),
                          width: framebufferWidth(), height: framebufferHeight())
    }

    static func start() {
        guard enabled, active == nil else { return }
        _ = regions.drain()
        let probe = PerformanceProbe()
        active = probe
        let display = CADisplayLink(target: probe, selector: #selector(tick(_:)))
        probe.link = display
        display.add(to: .main, forMode: .common)
        print("PG_PERF start")
    }

    static func stop() {
        guard let probe = active else { return }
        probe.link?.invalidate()
        probe.finishTap()
        probe.report(at: CACurrentMediaTime())
        active = nil
        print("PG_PERF stop")
    }

    static func beginDraw() {
        active?.drawStart = CACurrentMediaTime()
    }

    static func endDraw() {
        guard let probe = active, let start = probe.drawStart else { return }
        probe.drawStart = nil
        probe.drawCosts.append((CACurrentMediaTime() - start) * 1000)
        probe.pendingDraw = true
    }

    static func fingerUp() {
        guard let probe = active else { return }
        let now = CACurrentMediaTime()
        probe.finishTap()
        probe.up = now
    }

    static func acknowledge() {
        guard let probe = active, let start = probe.up, probe.acknowledgment == nil else { return }
        probe.acknowledgment = (CACurrentMediaTime() - start) * 1000
    }

    static func enqueue() {
        guard let probe = active, let start = probe.up, probe.dispatch == nil else { return }
        probe.dispatch = (CACurrentMediaTime() - start) * 1000
    }

    static func released() {
        guard let probe = active, let start = probe.up, probe.release == nil else { return }
        probe.release = (CACurrentMediaTime() - start) * 1000
    }

    static func cancelTap() {
        active?.finishTap(cancelled: true)
    }

    private func finishTap(cancelled: Bool = false) {
        guard up != nil else { return }
        print("PG_PERF tap ack_ms=\(acknowledgment ?? -1) enqueue_ms=\(dispatch ?? -1) release_ms=\(release ?? -1) cancelled=\(cancelled ? 1 : 0)")
        up = nil
        acknowledgment = nil
        dispatch = nil
        release = nil
    }

    @objc private func tick(_ display: CADisplayLink) {
        let now = CACurrentMediaTime()
        let interval = display.targetTimestamp - display.timestamp
        if let last = previousTick, interval > 0, now - last > 1.5 * interval {
            stalls += 1
        }
        previousTick = now
        if pendingDraw {
            opportunities += 1
            pendingDraw = false
        }
        if now - windowStart >= 1 { report(at: now) }
    }

    private func report(at now: CFTimeInterval) {
        let values = drawCosts.sorted()
        let p95 = values.isEmpty ? -1 : values[Int(ceil(0.95 * Double(values.count))) - 1]
        let sample = Self.regions.drain()
        print("PG_PERF window seconds=\(now - windowStart) regions=\(sample.count) pixels=\(sample.pixels) "
              + "width=\(sample.width) height=\(sample.height) resized=\(sample.resized ? 1 : 0) "
              + "draws=\(values.count) opportunities=\(opportunities) stalls=\(stalls) draw_p95_ms=\(p95)")
        windowStart = now
        drawCosts.removeAll(keepingCapacity: true)
        opportunities = 0
        stalls = 0
    }
}
