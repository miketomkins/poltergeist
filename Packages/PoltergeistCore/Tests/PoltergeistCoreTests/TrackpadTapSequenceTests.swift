import XCTest
import PoltergeistCore

final class TrackpadTapSequenceTests: XCTestCase {
    func testSinglePressIsImmediateAndOnlyReleaseWaits() {
        var sequence = TrackpadTapSequence()
        XCTAssertEqual(sequence.tapped(), .press)
        XCTAssertTrue(sequence.timeout())
        XCTAssertFalse(sequence.finish())
    }

    func testDoubleTapCompletesExactlyTwoPairs() {
        var sequence = TrackpadTapSequence()
        XCTAssertEqual(sequence.tapped(), .press)
        sequence.secondContactBegan()
        XCTAssertFalse(sequence.timeout())
        XCTAssertEqual(sequence.tapped(), .releaseThenClick)
        XCTAssertFalse(sequence.finish())
        XCTAssertFalse(sequence.timeout())
    }

    func testSecondPanContinuesExistingPressWithoutExtraClick() {
        var sequence = TrackpadTapSequence()
        XCTAssertEqual(sequence.tapped(), .press)
        sequence.secondContactBegan()
        sequence.panBegan()
        XCTAssertTrue(sequence.isDragging)
        XCTAssertFalse(sequence.awaitingGesture)
        XCTAssertFalse(sequence.timeout())
        XCTAssertEqual(sequence.tapped(), .ignore)
        XCTAssertTrue(sequence.finish())
        XCTAssertFalse(sequence.finish())
    }

    func testOrdinaryMotionNeverStartsDrag() {
        var sequence = TrackpadTapSequence()
        sequence.secondContactBegan()
        sequence.panBegan()
        XCTAssertFalse(sequence.isDragging)
        XCTAssertFalse(sequence.finish())
    }

    func testInterruptionsBalanceEveryHeldState() {
        for stage in 0...2 {
            var sequence = TrackpadTapSequence()
            XCTAssertEqual(sequence.tapped(), .press)
            if stage > 0 { sequence.secondContactBegan() }
            if stage > 1 { sequence.panBegan() }
            XCTAssertTrue(sequence.finish())
            XCTAssertFalse(sequence.finish())
            XCTAssertFalse(sequence.timeout())
            XCTAssertFalse(sequence.awaitingGesture)
            XCTAssertFalse(sequence.isDragging)
        }
    }
}
