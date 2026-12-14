import XCTest
import CoreGraphics
@testable import PoltergeistCore

final class DisplayLayoutTests: XCTestCase {
    private let size = CGSize(width: 7680, height: 2160)
    private let left = DisplayRegion(id: 42, rect: CGRect(x: 0, y: 0, width: 3840, height: 2160))
    private let right = DisplayRegion(id: 0, rect: CGRect(x: 3840, y: 0, width: 3840, height: 2160))

    func testStableIDSurvivesReorderingAndResizeWithoutUsingOldCoordinates() throws {
        let layout = DisplayLayout(framebufferSize: size, reported: [left, right], fallback: .stacked)
        XCTAssertFalse(layout.isManual)
        XCTAssertEqual(layout.visibleRect(for: .all), CGRect(origin: .zero, size: size))
        XCTAssertEqual(layout.selection(for: right), .monitor(0))
        let preference = DisplayPreference(selection: layout.selection(for: right), fallback: .stacked)
        let data = try JSONEncoder().encode(preference)
        let saved = try JSONDecoder().decode(DisplayPreference.self, from: data)
        XCTAssertEqual(saved, preference)

        let reducedSize = CGSize(width: 5760, height: 2160)
        let stale = DisplayLayout(framebufferSize: reducedSize, reported: [left, right])
        XCTAssertEqual(stale.resolvedSelection(saved.selection), .all)
        XCTAssertEqual(stale.visibleRect(for: saved.selection), stale.bounds)
        XCTAssertEqual(stale.visibleRect(for: .followCursor, previous: right.rect), stale.bounds)
        let reduced = DisplayRegion(id: right.id, rect: CGRect(x: 3840, y: 180, width: 1920, height: 1080))
        let restored = DisplayLayout(framebufferSize: reducedSize, reported: [reduced, left])
        XCTAssertEqual(restored.resolvedSelection(saved.selection), .monitor(0))
        XCTAssertEqual(restored.visibleRect(for: saved.selection), reduced.rect)
        XCTAssertEqual(restored.visibleRect(for: .monitor(77)), restored.bounds)
        XCTAssertEqual(restored.selection(for: right), .all)
    }

    func testNoMetadataOrSingleScreenNeverGuessesASplit() {
        for report in [[], [left]] {
            let layout = DisplayLayout(framebufferSize: size, reported: report)
            XCTAssertTrue(layout.regions.isEmpty)
            XCTAssertFalse(layout.isManual)
            XCTAssertEqual(layout.resolvedSelection(.followCursor), .all)
            XCTAssertEqual(layout.visibleRect(for: .monitor(42)), layout.bounds)
        }
    }

    func testFollowCursorRespectsEdgesGapsAndRemovedDisplays() {
        let short = DisplayRegion(id: 8, rect: CGRect(x: 4000, y: 100, width: 2560, height: 1440))
        let layout = DisplayLayout(framebufferSize: size, reported: [left, short])
        XCTAssertEqual(layout.resolvedSelection(.followCursor), .followCursor)
        XCTAssertEqual(layout.visibleRect(for: .followCursor, cursor: .zero), left.rect)
        XCTAssertEqual(layout.visibleRect(for: .followCursor, cursor: short.rect.origin, previous: left.rect), short.rect)
        let gap = CGPoint(x: 3900, y: 120)
        XCTAssertEqual(layout.visibleRect(for: .followCursor, cursor: gap, previous: left.rect), left.rect)
        XCTAssertEqual(layout.visibleRect(for: .followCursor, cursor: gap, previous: right.rect), layout.bounds)
        XCTAssertEqual(layout.visibleRect(for: .followCursor, cursor: CGPoint(x: CGFloat.nan, y: 0)), layout.bounds)
        XCTAssertEqual(layout.visibleRect(for: .monitor(8), cursor: .zero), short.rect)
        let adjacent = DisplayLayout(framebufferSize: size, reported: [left, right])
        XCTAssertEqual(adjacent.visibleRect(for: .followCursor, cursor: right.rect.origin), right.rect)
    }

    func testExplicitFallbackCoversEveryPixelWithoutConfusingManualAndServerIDs() throws {
        let oddSize = CGSize(width: 101, height: 51)
        for fallback in [DisplayFallback.sideBySide, .stacked] {
            let layout = DisplayLayout(framebufferSize: oddSize, fallback: fallback)
            XCTAssertTrue(layout.isManual)
            let first = layout.visibleRect(for: .manual(0))
            let second = layout.visibleRect(for: .manual(1))
            XCTAssertEqual(first.union(second), layout.bounds)
            XCTAssertTrue(first.intersection(second).isEmpty)
            XCTAssertEqual(second.origin, fallback == .sideBySide ? CGPoint(x: 50, y: 0) : CGPoint(x: 0, y: 25))
            XCTAssertEqual(layout.visibleRect(for: .followCursor, cursor: second.origin), second)
            XCTAssertEqual(layout.selection(for: try XCTUnwrap(layout.regions.last)), .manual(1))
            XCTAssertEqual(layout.resolvedSelection(.manual(1)), .manual(1))
            for unavailable in [DisplaySelection.manual(-1), .manual(2), .monitor(0)] {
                XCTAssertEqual(layout.visibleRect(for: unavailable), layout.bounds)
                XCTAssertEqual(layout.resolvedSelection(unavailable), .all)
            }
        }
        let reported = DisplayLayout(framebufferSize: size, reported: [left, right])
        XCTAssertEqual(reported.resolvedSelection(.manual(0)), .all)
        XCTAssertEqual(reported.visibleRect(for: .manual(0)), reported.bounds)
    }

    func testRejectsAmbiguousMirroredAndMalformedReports() {
        for invalid in [left, DisplayRegion(id: 42, rect: right.rect),
                        DisplayRegion(id: 5, rect: left.rect),
                        DisplayRegion(id: 5, rect: right.rect.offsetBy(dx: -1, dy: 0)),
                        DisplayRegion(id: 5, rect: right.rect.offsetBy(dx: 1, dy: 0)),
                        DisplayRegion(id: 5, rect: CGRect(x: 7000, y: 0, width: -10, height: 5)),
                        DisplayRegion(id: 5, rect: CGRect(x: 3900.5, y: 0, width: 100, height: 100)),
                        DisplayRegion(id: 5, rect: CGRect(x: CGFloat.nan, y: 0, width: 20, height: 20)),
                        DisplayRegion(id: 5, rect: .zero)] {
            let layout = DisplayLayout(framebufferSize: size, reported: [left, invalid])
            XCTAssertTrue(layout.regions.isEmpty)
            XCTAssertEqual(layout.visibleRect(for: .monitor(left.id)), layout.bounds)
        }
    }

    func testInvalidOrTinyFramebufferCannotCreateEmptyHalves() {
        for w in [CGFloat.nan, .infinity, -1, 0, 0.5, 65536] {
            let layout = DisplayLayout(framebufferSize: CGSize(width: w, height: 10), fallback: .stacked)
            XCTAssertEqual(layout.bounds, .zero)
            XCTAssertTrue(layout.regions.isEmpty)
        }
        let tiny = CGSize(width: 1, height: 1)
        XCTAssertTrue(DisplayLayout(framebufferSize: tiny, fallback: .sideBySide).regions.isEmpty)
        XCTAssertTrue(DisplayLayout(framebufferSize: tiny, fallback: .stacked).regions.isEmpty)
    }

    func testMissingAndUnknownPreferencesDefaultToAll() throws {
        for json in ["{}", #"{"selection":{"unknown":{}},"fallback":"unknown"}"#, "null"] {
            XCTAssertEqual(try JSONDecoder().decode(DisplayPreference.self, from: Data(json.utf8)),
                           DisplayPreference())
        }
    }

    func testComputerRoundTripAndDestinationChanges() throws {
        var screen = SavedScreen(name: "First", host: "first.invalid")
        screen.displayPreference = DisplayPreference(selection: .monitor(UInt32.max), fallback: .stacked)
        let data = try JSONEncoder().encode(screen)
        XCTAssertEqual(try JSONDecoder().decode(SavedScreen.self, from: data), screen)
        XCTAssertEqual(screen.duplicateSettings(sortIndex: 1).displayPreference, DisplayPreference())
        screen.setHost("second.invalid")
        XCTAssertEqual(screen.displayPreference, DisplayPreference())
    }

    @MainActor
    func testPreferencePersistsPerComputerWithoutRevertingEditsOrRevivingDeletedScreens() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("library.json")
        let store = LibraryStore(fileURL: url)
        let original = SavedScreen(name: "A", host: "a.invalid")
        let other = SavedScreen(name: "B", host: "b.invalid")
        XCTAssertTrue(store.upsert(original))
        XCTAssertTrue(store.upsert(other))
        var renamed = original
        renamed.name = "Renamed"
        XCTAssertTrue(store.upsert(renamed))
        let preference = DisplayPreference(selection: .manual(1), fallback: .sideBySide)
        store.recordDisplay(preference, for: original)
        let reloaded = LibraryStore(fileURL: url)
        var changed = try XCTUnwrap(reloaded.screens.first)
        XCTAssertEqual(changed.name, renamed.name)
        XCTAssertEqual(changed.displayPreference, preference)
        XCTAssertEqual(reloaded.screens.last, other)

        changed.port += 1
        XCTAssertTrue(reloaded.upsert(changed))
        XCTAssertEqual(reloaded.screens.first?.displayPreference, DisplayPreference())
        reloaded.recordDisplay(preference, for: original)
        XCTAssertEqual(LibraryStore(fileURL: url).screens.first?.displayPreference, DisplayPreference())
        XCTAssertTrue(reloaded.delete(screenID: original.id))
        reloaded.recordDisplay(preference, for: changed)
        XCTAssertEqual(LibraryStore(fileURL: url).screens, [other])
    }
}
