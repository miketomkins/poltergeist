import XCTest
import CoreGraphics
@testable import PoltergeistCore

final class ViewportTransformTests: XCTestCase {
    private let accuracy: CGFloat = 0.0001

    private func assertRect(_ rect: CGRect, _ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat,
                            file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(rect.minX, x, accuracy: accuracy, file: file, line: line)
        XCTAssertEqual(rect.minY, y, accuracy: accuracy, file: file, line: line)
        XCTAssertEqual(rect.width, w, accuracy: accuracy, file: file, line: line)
        XCTAssertEqual(rect.height, h, accuracy: accuracy, file: file, line: line)
    }

    func testWideFramebufferIsLetterboxedVertically() {
        let t = ViewportTransform(framebufferSize: CGSize(width: 1000, height: 500),
                                  viewSize: CGSize(width: 500, height: 500))
        assertRect(t.displayRect, 0, 125, 500, 250)
        XCTAssertEqual(t.zoom, 1)
        XCTAssertEqual(t.offset, .zero)
    }

    func testTallFramebufferIsPillarboxed() {
        let t = ViewportTransform(framebufferSize: CGSize(width: 500, height: 1000),
                                  viewSize: CGSize(width: 500, height: 500))
        assertRect(t.displayRect, 125, 0, 250, 500)
    }

    func testSameAspectFillsView() {
        let t = ViewportTransform(framebufferSize: CGSize(width: 1920, height: 1080),
                                  viewSize: CGSize(width: 960, height: 540))
        assertRect(t.displayRect, 0, 0, 960, 540)
    }

    func testZeroSizesDoNotDivideByZero() {
        var t = ViewportTransform(framebufferSize: .zero, viewSize: CGSize(width: 100, height: 100))
        XCTAssertEqual(t.displayRect, .zero)
        XCTAssertEqual(t.framebufferPoint(forViewPoint: CGPoint(x: 10, y: 10)), .zero)
        XCTAssertEqual(t.viewPoint(forFramebufferPoint: CGPoint(x: 10, y: 10)), .zero)
        t.pan(by: CGSize(width: 10, height: 10))
        t.zoom(by: 2, around: CGPoint(x: 5, y: 5))
        XCTAssertEqual(t.displayRect, .zero)

        let t2 = ViewportTransform(framebufferSize: CGSize(width: 100, height: 100), viewSize: .zero)
        XCTAssertEqual(t2.displayRect, .zero)
        XCTAssertEqual(t2.framebufferPoint(forViewPoint: CGPoint(x: 1, y: 1)), .zero)
        XCTAssertEqual(t2.viewPoint(forFramebufferPoint: CGPoint(x: 1, y: 1)), .zero)
    }

    func testPointMappingAtZoomOne() {
        let t = ViewportTransform(framebufferSize: CGSize(width: 1000, height: 500),
                                  viewSize: CGSize(width: 500, height: 500))
        let fb = t.framebufferPoint(forViewPoint: CGPoint(x: 250, y: 250))
        XCTAssertEqual(fb.x, 500, accuracy: accuracy)
        XCTAssertEqual(fb.y, 250, accuracy: accuracy)
        let view = t.viewPoint(forFramebufferPoint: CGPoint(x: 0, y: 0))
        XCTAssertEqual(view.x, 0, accuracy: accuracy)
        XCTAssertEqual(view.y, 125, accuracy: accuracy)
    }

    func testPointMappingRoundTrip() {
        var t = ViewportTransform(framebufferSize: CGSize(width: 1920, height: 1080),
                                  viewSize: CGSize(width: 390, height: 700))
        t.zoom(by: 3, around: CGPoint(x: 100, y: 300))
        t.pan(by: CGSize(width: -20, height: 15))
        let original = CGPoint(x: 800, y: 600)
        let viewPoint = t.viewPoint(forFramebufferPoint: original)
        let back = t.framebufferPoint(forViewPoint: viewPoint)
        XCTAssertEqual(back.x, original.x, accuracy: 0.001)
        XCTAssertEqual(back.y, original.y, accuracy: 0.001)
    }

    func testFramebufferPointIsClamped() {
        let t = ViewportTransform(framebufferSize: CGSize(width: 1000, height: 500),
                                  viewSize: CGSize(width: 500, height: 500))
        let low = t.framebufferPoint(forViewPoint: CGPoint(x: -100, y: -100))
        XCTAssertEqual(low, .zero)
        let high = t.framebufferPoint(forViewPoint: CGPoint(x: 9999, y: 9999))
        XCTAssertLessThan(high.x, 1000)
        XCTAssertLessThan(high.y, 500)
        XCTAssertGreaterThan(high.x, 999)
        XCTAssertGreaterThan(high.y, 499)
    }

    func testZoomAroundCenterKeepsAnchorFixed() {
        var t = ViewportTransform(framebufferSize: CGSize(width: 1000, height: 500),
                                  viewSize: CGSize(width: 500, height: 500))
        let anchor = CGPoint(x: 250, y: 250)
        let before = t.framebufferPoint(forViewPoint: anchor)
        t.zoom(by: 2, around: anchor)
        XCTAssertEqual(t.zoom, 2, accuracy: accuracy)
        let after = t.framebufferPoint(forViewPoint: anchor)
        XCTAssertEqual(after.x, before.x, accuracy: 0.001)
        XCTAssertEqual(after.y, before.y, accuracy: 0.001)
    }

    func testZoomAroundOffCenterAnchorKeepsAnchorFixed() {
        var t = ViewportTransform(framebufferSize: CGSize(width: 1000, height: 500),
                                  viewSize: CGSize(width: 500, height: 500))
        let anchor = CGPoint(x: 100, y: 250)
        let before = t.framebufferPoint(forViewPoint: anchor)
        t.zoom(by: 2, around: anchor)
        let after = t.framebufferPoint(forViewPoint: anchor)
        XCTAssertEqual(after.x, before.x, accuracy: 0.001)
        XCTAssertEqual(after.y, before.y, accuracy: 0.001)
        XCTAssertEqual(t.offset.x, 150, accuracy: 0.001)
    }

    func testZoomIsClamped() {
        var t = ViewportTransform(framebufferSize: CGSize(width: 1000, height: 500),
                                  viewSize: CGSize(width: 500, height: 500))
        t.zoom(by: 100, around: CGPoint(x: 250, y: 250))
        XCTAssertEqual(t.zoom, 8, accuracy: accuracy)
        t.zoom(by: 0.0001, around: CGPoint(x: 250, y: 250))
        XCTAssertEqual(t.zoom, 1, accuracy: accuracy)
        XCTAssertEqual(t.offset.x, 0, accuracy: accuracy)
        XCTAssertEqual(t.offset.y, 0, accuracy: accuracy)
    }

    func testPanIsIgnoredAtZoomOne() {
        var t = ViewportTransform(framebufferSize: CGSize(width: 1000, height: 500),
                                  viewSize: CGSize(width: 500, height: 500))
        t.pan(by: CGSize(width: 50, height: 50))
        XCTAssertEqual(t.offset, .zero)
    }

    func testPanIsClampedWhenZoomed() {
        var t = ViewportTransform(framebufferSize: CGSize(width: 1000, height: 500),
                                  viewSize: CGSize(width: 500, height: 500))
        t.zoom(by: 2, around: CGPoint(x: 250, y: 250))
        // Content is 1000 x 500 in a 500 x 500 view: x may move +-250, y is fully covered.
        t.pan(by: CGSize(width: 10_000, height: 10_000))
        XCTAssertEqual(t.offset.x, 250, accuracy: accuracy)
        XCTAssertEqual(t.offset.y, 0, accuracy: accuracy)
        t.pan(by: CGSize(width: -10_000, height: -10_000))
        XCTAssertEqual(t.offset.x, -250, accuracy: accuracy)
        let rect = t.displayRect
        XCTAssertEqual(rect.maxX, 500, accuracy: accuracy)
        XCTAssertLessThanOrEqual(rect.minX, 0)
    }

    func testResetRestoresFit() {
        var t = ViewportTransform(framebufferSize: CGSize(width: 1000, height: 500),
                                  viewSize: CGSize(width: 500, height: 500))
        t.zoom(by: 4, around: CGPoint(x: 10, y: 10))
        t.pan(by: CGSize(width: 30, height: 30))
        t.reset()
        XCTAssertEqual(t.zoom, 1)
        XCTAssertEqual(t.offset, .zero)
        assertRect(t.displayRect, 0, 125, 500, 250)
    }
}
