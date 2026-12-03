import XCTest
@testable import PoltergeistCore

final class ModifiersTests: XCTestCase {
    func testModifierKeysyms() {
        XCTAssertEqual(ModifierKey.shift.keysym, 0xFFE1)
        XCTAssertEqual(ModifierKey.control.keysym, 0xFFE3)
        XCTAssertEqual(ModifierKey.option.keysym, 0xFFE9)
        XCTAssertEqual(ModifierKey.command.keysym, 0xFFEB)
    }

    func testModifierSymbols() {
        XCTAssertEqual(ModifierKey.shift.symbol, "\u{21E7}")
        XCTAssertEqual(ModifierKey.control.symbol, "\u{2303}")
        XCTAssertEqual(ModifierKey.option.symbol, "\u{2325}")
        XCTAssertEqual(ModifierKey.command.symbol, "\u{2318}")
    }

    func testInitialStateIsOff() {
        let state = ModifierState()
        for key in ModifierKey.allCases {
            XCTAssertEqual(state.latch(for: key), .off)
        }
        XCTAssertTrue(state.active.isEmpty)
    }

    func testLatchCycle() {
        var state = ModifierState()
        state.tap(.shift)
        XCTAssertEqual(state.latch(for: .shift), .once)
        state.tap(.shift)
        XCTAssertEqual(state.latch(for: .shift), .locked)
        state.tap(.shift)
        XCTAssertEqual(state.latch(for: .shift), .off)
        XCTAssertEqual(state, ModifierState())
    }

    func testActiveInCaseIterableOrder() {
        var state = ModifierState()
        state.tap(.command)
        state.tap(.shift)
        state.tap(.control)
        state.tap(.control)
        XCTAssertEqual(state.active, [.shift, .control, .command])
    }

    func testConsumeOnceKeepsLocked() {
        var state = ModifierState()
        state.tap(.shift)
        state.tap(.control)
        state.tap(.control)
        state.consumeOnce()
        XCTAssertEqual(state.latch(for: .shift), .off)
        XCTAssertEqual(state.latch(for: .control), .locked)
        XCTAssertEqual(state.active, [.control])
    }
}
