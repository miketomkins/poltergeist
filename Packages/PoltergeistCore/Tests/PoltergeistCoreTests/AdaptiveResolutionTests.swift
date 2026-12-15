import XCTest
@testable import PoltergeistCore

final class AdaptiveResolutionTests: XCTestCase {
    private let desktop = CGSize(width: 7680, height: 2160)
    private let movement = CGRect(x: 3840, y: 0, width: 1100, height: 800)

    func testMotionRequiresSustainedPressureAndBoundsDualDisplayBitmap() {
        var policy = AdaptiveResolution()
        for t in [0.0, 0.04, 0.08] {
            XCTAssertEqual(policy.update(size: desktop, dirty: movement, at: t), .full)
        }
        guard case let .reduced(w, h) = policy.update(size: desktop, dirty: movement, at: 0.12)
        else { return XCTFail("expected reduced motion resolution") }
        XCTAssertLessThanOrEqual(w * h, 2_000_000)
        XCTAssertLessThanOrEqual(w, 3072)
        XCTAssertEqual(Double(w) / Double(h), 7680.0 / 2160, accuracy: 0.01)
        XCTAssertEqual(policy.update(size: desktop, dirty: movement, at: 0.13), .coalesce)
        XCTAssertEqual(policy.timeUntilFull(at: 0.25), 0.08, accuracy: 0.0001)
        XCTAssertEqual(policy.timeUntilFull(at: 0.35), 0)
    }

    func testSmallUpdatesDoNotDelayIdleRestore() {
        var policy = AdaptiveResolution()
        for t in [0.0, 0.04, 0.08, 0.12] {
            _ = policy.update(size: desktop, dirty: movement, at: t)
        }
        let cursor = CGRect(x: 0, y: 0, width: 20, height: 20)
        _ = policy.update(size: desktop, dirty: cursor, at: 0.29)
        XCTAssertEqual(policy.timeUntilFull(at: 0.30), 0.02, accuracy: 0.0001)
        XCTAssertEqual(policy.update(size: desktop, dirty: cursor, at: 0.33), .full)
        XCTAssertEqual(policy.update(size: desktop, dirty: movement, at: 0.35), .full)
    }

    func testSmallDisplaysIsolatedUpdatesAndOffscreenDirtStayFull() {
        var policy = AdaptiveResolution()
        let hd = CGSize(width: 1920, height: 1080)
        for i in 0..<8 {
            XCTAssertEqual(policy.update(size: hd, dirty: .infinite, at: Double(i) * 0.04), .full)
        }
        for i in 0..<8 {
            XCTAssertEqual(policy.update(size: desktop, dirty: movement, at: Double(i) * 0.3), .full)
        }
        for i in 0..<8 {
            let outside = movement.offsetBy(dx: 8000, dy: 0)
            XCTAssertEqual(policy.update(size: desktop, dirty: outside, at: 3 + Double(i) * 0.04), .full)
        }
    }

    func testResizeAndInvalidTimestampsDiscardPressure() {
        var policy = AdaptiveResolution()
        for t in [0.0, 0.04, 0.08, 0.12] {
            _ = policy.update(size: desktop, dirty: movement, at: t)
        }
        let rotated = CGSize(width: 2160, height: 7680)
        XCTAssertEqual(policy.update(size: rotated, dirty: .infinite, at: 0.14), .full)
        XCTAssertEqual(policy.timeUntilFull(at: 0.14), 0)
        XCTAssertEqual(policy.update(size: rotated, dirty: .infinite, at: .nan), .full)
        XCTAssertEqual(policy.update(size: .zero, dirty: .infinite, at: 0), .full)
    }
}
