import XCTest
@testable import PoltergeistCore

final class KeysymTests: XCTestCase {
    func testAscii() {
        XCTAssertEqual(X11Keysym.keysym(for: "a"), 0x61)
        XCTAssertEqual(X11Keysym.keysym(for: "A"), 0x41)
        XCTAssertEqual(X11Keysym.keysym(for: " "), 0x20)
        XCTAssertEqual(X11Keysym.keysym(for: "~"), 0x7E)
        XCTAssertEqual(X11Keysym.keysym(for: "0"), 0x30)
    }

    func testLatin1() {
        XCTAssertEqual(X11Keysym.keysym(for: "\u{E9}"), 0xE9)
        XCTAssertEqual(X11Keysym.keysym(for: "\u{FF}"), 0xFF)
        XCTAssertEqual(X11Keysym.keysym(for: "\u{A0}"), 0xA0)
    }

    func testUnicode() {
        XCTAssertEqual(X11Keysym.keysym(for: "\u{20AC}"), 0x010020AC)
        XCTAssertEqual(X11Keysym.keysym(for: "\u{4E2D}"), 0x01004E2D)
        XCTAssertEqual(X11Keysym.keysym(for: "\u{1F600}"), 0x0101F600)
    }

    func testNewlineAndTab() {
        XCTAssertEqual(X11Keysym.keysym(for: "\n"), 0xFF0D)
        XCTAssertEqual(X11Keysym.keysym(for: "\r"), 0xFF0D)
        XCTAssertEqual(X11Keysym.keysym(for: "\t"), 0xFF09)
    }

    func testControlCharactersHaveNoMapping() {
        XCTAssertNil(X11Keysym.keysym(for: "\u{01}"))
        XCTAssertNil(X11Keysym.keysym(for: "\u{85}"))
    }

    func testNamedConstants() {
        XCTAssertEqual(X11Keysym.backspace, 0xFF08)
        XCTAssertEqual(X11Keysym.returnKey, 0xFF0D)
        XCTAssertEqual(X11Keysym.escape, 0xFF1B)
        XCTAssertEqual(X11Keysym.tab, 0xFF09)
        XCTAssertEqual(X11Keysym.forwardDelete, 0xFFFF)
    }
}
