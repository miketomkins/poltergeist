import XCTest
@testable import PoltergeistCore

final class ToolbarKeyTests: XCTestCase {
    func testNavigationKeysyms() {
        XCTAssertEqual(ToolbarKey.escape.keysym, 0xFF1B)
        XCTAssertEqual(ToolbarKey.tab.keysym, 0xFF09)
        XCTAssertEqual(ToolbarKey.left.keysym, 0xFF51)
        XCTAssertEqual(ToolbarKey.up.keysym, 0xFF52)
        XCTAssertEqual(ToolbarKey.right.keysym, 0xFF53)
        XCTAssertEqual(ToolbarKey.down.keysym, 0xFF54)
        XCTAssertEqual(ToolbarKey.home.keysym, 0xFF50)
        XCTAssertEqual(ToolbarKey.end.keysym, 0xFF57)
        XCTAssertEqual(ToolbarKey.pageUp.keysym, 0xFF55)
        XCTAssertEqual(ToolbarKey.pageDown.keysym, 0xFF56)
        XCTAssertEqual(ToolbarKey.forwardDelete.keysym, 0xFFFF)
    }

    func testFunctionKeysyms() {
        let keys: [ToolbarKey] = [.f1, .f2, .f3, .f4, .f5, .f6, .f7, .f8, .f9, .f10, .f11, .f12]
        XCTAssertEqual(keys.first?.keysym, 0xFFBE)
        XCTAssertEqual(keys.last?.keysym, 0xFFC9)
        for (index, key) in keys.enumerated() {
            XCTAssertEqual(key.keysym, 0xFFBE + UInt32(index))
            XCTAssertEqual(key.label, "F\(index + 1)")
        }
    }

    func testKeysymsAreUnique() {
        let all = ToolbarKey.allCases.map { $0.keysym }
        XCTAssertEqual(Set(all).count, all.count)
    }

    func testSharedConstantsMatchX11Keysym() {
        XCTAssertEqual(ToolbarKey.escape.keysym, X11Keysym.escape)
        XCTAssertEqual(ToolbarKey.tab.keysym, X11Keysym.tab)
        XCTAssertEqual(ToolbarKey.forwardDelete.keysym, X11Keysym.forwardDelete)
        XCTAssertEqual(X11Keysym.backspace, 0xFF08)
        XCTAssertEqual(X11Keysym.returnKey, 0xFF0D)
    }

    func testLabelsAndImages() {
        XCTAssertEqual(ToolbarKey.escape.label, "esc")
        XCTAssertEqual(ToolbarKey.up.systemImage, "arrow.up")
        XCTAssertEqual(ToolbarKey.down.systemImage, "arrow.down")
        XCTAssertEqual(ToolbarKey.left.systemImage, "arrow.left")
        XCTAssertEqual(ToolbarKey.right.systemImage, "arrow.right")
        XCTAssertNil(ToolbarKey.f5.systemImage)
        XCTAssertNil(ToolbarKey.escape.systemImage)
        for key in ToolbarKey.allCases {
            XCTAssertFalse(key.label.isEmpty)
        }
    }
}
