import CoreGraphics
import XCTest
@testable import PoltergeistCore

final class ThumbnailCaptureTests: XCTestCase {
    private func makeStore() -> ThumbnailStore {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        return ThumbnailStore(directory: directory)
    }

    func testRapidReconnectDiscardsEarlierCompletionWithoutLosingPreviousFile() throws {
        let store = makeStore()
        let id = UUID()
        try store.save(Data([1]), for: id)
        let first = store.beginCapture(for: id)
        let next = store.beginCapture(for: id)
        XCTAssertFalse(try store.save(Data([2]), ifCurrent: first))
        XCTAssertEqual(store.data(for: id), Data([1]))
        XCTAssertTrue(try store.save(Data([3]), ifCurrent: next))
        XCTAssertFalse(try store.save(Data([4]), ifCurrent: first))
        XCTAssertEqual(store.data(for: id), Data([3]))
    }

    func testReconnectWithoutFrameKeepsPendingPublicationUntilAReplacementIsWritten() throws {
        let store = makeStore()
        let id = UUID()
        let first = store.beginCapture(for: id)
        XCTAssertTrue(try store.save(Data([1]), ifCurrent: first))
        let next = store.beginCapture(for: id)
        XCTAssertFalse(store.isCurrent(first))
        XCTAssertTrue(store.isLastWritten(first))
        XCTAssertFalse(store.isLastWritten(next))
        XCTAssertTrue(try store.save(Data([2]), ifCurrent: next))
        XCTAssertFalse(store.isLastWritten(first))
        XCTAssertTrue(store.isLastWritten(next))
        try store.save(Data([3]), for: id)
        XCTAssertFalse(store.isLastWritten(next))
    }

    func testDeleteBetweenWriteAndPublicationInvalidatesPendingCacheUpdate() throws {
        let store = makeStore()
        let id = UUID()
        let capture = store.beginCapture(for: id)
        XCTAssertTrue(try store.save(Data([1]), ifCurrent: capture))
        store.delete(for: id)
        XCTAssertFalse(store.isCurrent(capture))
        XCTAssertFalse(store.isLastWritten(capture))
        XCTAssertFalse(try store.save(Data([2]), ifCurrent: capture))
        XCTAssertNil(store.data(for: id))
    }

    func testCleanupInvalidatesInFlightCaptureEvenBeforeDirectoryExists() throws {
        let store = makeStore()
        let deleted = store.beginCapture(for: UUID())
        let kept = store.beginCapture(for: UUID())
        store.removeOrphans(keeping: [kept.screenID])
        XCTAssertFalse(try store.save(Data([1]), ifCurrent: deleted))
        XCTAssertTrue(try store.save(Data([2]), ifCurrent: kept))
        XCTAssertNil(store.data(for: deleted.screenID))
    }

    func testSnapshotIsBoundedAndIndependentOfMutableFramebuffer() throws {
        let width = 3840, height = 2160
        let count = width * height * 4
        let pixels = UnsafeMutableRawPointer.allocate(byteCount: count, alignment: 16)
        defer { pixels.deallocate() }
        memset(pixels, 0xff, count)
        let provider = try XCTUnwrap(CGDataProvider(dataInfo: nil, data: pixels, size: count,
                                                  releaseData: { _, _, _ in }))
        let frame = try XCTUnwrap(CGImage(
            width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGBitmapInfo(rawValue: CGBitmapInfo.byteOrder32Little.rawValue
                                     | CGImageAlphaInfo.noneSkipFirst.rawValue),
            provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent
        ))
        let snapshot = try XCTUnwrap(ThumbnailSnapshot.make(from: frame))
        memset(pixels, 0, count)
        XCTAssertEqual(snapshot.width, 720)
        XCTAssertEqual(snapshot.height, 405)
        let data = try XCTUnwrap(snapshot.dataProvider?.data) as Data
        XCTAssertEqual(Array(data.prefix(3)), [0xff, 0xff, 0xff])
    }
}
