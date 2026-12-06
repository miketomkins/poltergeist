import XCTest
import CoreGraphics
@testable import PoltergeistCore

/// Scaling modes, system shortcuts and ring placement for the reworked session toolbar (#7).
final class SessionControlsTests: XCTestCase {
    // MARK: Scaling

    /// A 2000x1000 remote screen in a 400x400 view: fit scale is 0.2 points per pixel.
    private func wideViewport() -> ViewportTransform {
        ViewportTransform(framebufferSize: CGSize(width: 2000, height: 1000),
                          viewSize: CGSize(width: 400, height: 400))
    }

    func testFitShowsTheWholeScreen() {
        var viewport = wideViewport()
        viewport.zoom(by: 3, around: CGPoint(x: 100, y: 100))
        viewport.apply(.fit)
        XCTAssertEqual(viewport.zoom, 1)
        XCTAssertEqual(viewport.displayRect, CGRect(x: 0, y: 100, width: 400, height: 200))
    }

    func testFillCoversTheViewWithoutBars() {
        var viewport = wideViewport()
        viewport.apply(.fill)
        XCTAssertEqual(viewport.zoom, 2, accuracy: 0.0001)
        let rect = viewport.displayRect
        XCTAssertEqual(rect.height, 400, accuracy: 0.0001)
        XCTAssertEqual(rect.width, 800, accuracy: 0.0001)
        XCTAssertEqual(rect.midX, 200, accuracy: 0.0001)
    }

    func testActualSizeMapsOnePixelToOneDevicePixel() {
        var viewport = wideViewport()
        // On a 2x display one framebuffer pixel should take 0.5 points.
        viewport.apply(.actualSize(screenScale: 2))
        XCTAssertEqual(viewport.displayRect.width / 2000, 0.5, accuracy: 0.0001)
        XCTAssertEqual(viewport.displayRect.midX, 200, accuracy: 0.0001)
    }

    func testActualSizeNeverZoomsOutPastFit() {
        // A small remote screen already shown larger than 1:1 stays at fit.
        var viewport = ViewportTransform(framebufferSize: CGSize(width: 100, height: 100),
                                         viewSize: CGSize(width: 400, height: 400))
        viewport.apply(.actualSize(screenScale: 3))
        XCTAssertEqual(viewport.zoom, 1)
    }

    func testScalingIsClampedToMaxZoom() {
        var viewport = ViewportTransform(framebufferSize: CGSize(width: 10000, height: 100),
                                         viewSize: CGSize(width: 100, height: 100))
        viewport.apply(.fill)
        XCTAssertEqual(viewport.zoom, ViewportTransform.maxZoom)
    }

    func testScalingOnDegenerateViewportDoesNotCrash() {
        var viewport = ViewportTransform(framebufferSize: .zero, viewSize: CGSize(width: 10, height: 10))
        viewport.apply(.fill)
        viewport.apply(.actualSize(screenScale: 2))
        XCTAssertEqual(viewport.zoom, 1)
    }

    // MARK: Shortcuts

    func testSystemShortcutsUseMacKeys() {
        XCTAssertEqual(SystemShortcut.spotlight.modifiers, [.command])
        XCTAssertEqual(SystemShortcut.spotlight.keysym, 0x0020)
        XCTAssertEqual(SystemShortcut.appSwitcher.modifiers, [.command])
        XCTAssertEqual(SystemShortcut.appSwitcher.keysym, 0xFF09)
        XCTAssertEqual(SystemShortcut.missionControl.modifiers, [.control])
        XCTAssertEqual(SystemShortcut.missionControl.keysym, 0xFF52)
        XCTAssertEqual(SystemShortcut.forceQuit.modifiers, [.option, .command])
        XCTAssertEqual(SystemShortcut.forceQuit.keysym, 0xFF1B)
        XCTAssertEqual(SystemShortcut.screenshot.modifiers, [.shift, .command])
        XCTAssertEqual(SystemShortcut.lockScreen.modifiers, [.control, .command])
    }

    func testEveryShortcutHasATitleAndSymbol() {
        for shortcut in SystemShortcut.allCases {
            XCTAssertFalse(shortcut.title.isEmpty, "\(shortcut)")
            XCTAssertFalse(shortcut.systemImage.isEmpty, "\(shortcut)")
            XCTAssertFalse(shortcut.modifiers.isEmpty, "\(shortcut)")
        }
    }

    func testShortcutKeyLabelShowsModifiersInMacOrder() {
        XCTAssertEqual(SystemShortcut.forceQuit.keyLabel, "\u{2325}\u{2318}esc")
        XCTAssertEqual(SystemShortcut.screenshot.keyLabel, "\u{21E7}\u{2318}4")
        XCTAssertEqual(SystemShortcut.lockScreen.keyLabel, "\u{2303}\u{2318}Q")
    }

    // MARK: Ring placement

    func testRingPlacementRoundTripsThroughStorage() {
        let placement = RingPlacement(x: 0.25, y: 0.8)
        XCTAssertEqual(RingPlacement(storage: placement.storageValue), placement)
    }

    func testRingPlacementRejectsGarbage() {
        XCTAssertNil(RingPlacement(storage: ""))
        XCTAssertNil(RingPlacement(storage: "abc"))
        XCTAssertNil(RingPlacement(storage: "0.5"))
        XCTAssertNil(RingPlacement(storage: "nan,0.5"))
    }

    func testRingPlacementClampsToUnitSquare() {
        XCTAssertEqual(RingPlacement(x: -1, y: 2), RingPlacement(x: 0, y: 1))
        XCTAssertEqual(RingPlacement(storage: "1.5,-0.2"), RingPlacement(x: 1, y: 0))
    }

    func testRingPlacementPointClampsInsideMargins() {
        let size = CGSize(width: 400, height: 800)
        XCTAssertEqual(RingPlacement(x: 0.5, y: 0.5).point(in: size, margin: 50), CGPoint(x: 200, y: 400))
        XCTAssertEqual(RingPlacement(x: 0, y: 1).point(in: size, margin: 50), CGPoint(x: 50, y: 750))
        XCTAssertEqual(RingPlacement(point: CGPoint(x: 100, y: 200), in: size), RingPlacement(x: 0.25, y: 0.25))
    }
}
