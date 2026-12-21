import XCTest
@testable import TsumugiCore

final class DeclinedCorrectionsTests: XCTestCase {
    private func correction(_ from: String, _ to: String) -> Correction {
        Correction(from: from, to: to, tail: from, fixedTail: to, gain: 1)
    }

    private func show(_ c: Correction, times: Int, in declined: inout DeclinedCorrections) {
        for _ in 0..<times { declined.noteShown(c) }
    }

    func testCorrectionIsDeclinedOnlyAfterBeingShownUpToTheLimit() {
        var declined = DeclinedCorrections()
        let c = correction("みて", "見て")
        show(c, times: DeclinedCorrections.showLimit - 1, in: &declined)
        XCTAssertFalse(declined.keys.contains(c.key))
        declined.noteShown(c)
        XCTAssertTrue(declined.keys.contains(c.key))
    }

    func testShowsAreCountedPerCorrection() {
        var declined = DeclinedCorrections()
        let a = correction("みて", "見て")
        let b = correction("後", "あと")
        show(a, times: DeclinedCorrections.showLimit - 1, in: &declined)
        show(b, times: DeclinedCorrections.showLimit - 1, in: &declined)
        XCTAssertTrue(declined.keys.isEmpty)
    }

    func testSameWordsAreTheSameCorrectionWhateverTheSurroundingText() {
        var declined = DeclinedCorrections()
        for tail in ["みて", "みてね", "みてから"] {
            declined.noteShown(Correction(from: "みて", to: "見て", tail: tail, fixedTail: tail, gain: 1))
        }
        XCTAssertEqual(declined.keys, [correction("みて", "見て").key])
    }

    func testRestoredKeysStayDeclined() {
        let c = correction("みて", "見て")
        let declined = DeclinedCorrections(keys: [c.key])
        XCTAssertTrue(declined.keys.contains(c.key))
    }

    func testDeclinedKeysAreForgottenAllAtOnceWhenOverCapacity() {
        let restored = (0..<DeclinedCorrections.capacity).map { correction("か\($0)", "火\($0)").key }
        var declined = DeclinedCorrections(keys: restored)
        let c = correction("みて", "見て")
        show(c, times: DeclinedCorrections.showLimit, in: &declined)
        XCTAssertTrue(declined.keys.isEmpty)
    }

    func testCapacityItselfIsKept() {
        let restored = (0..<DeclinedCorrections.capacity - 1).map { correction("か\($0)", "火\($0)").key }
        var declined = DeclinedCorrections(keys: restored)
        show(correction("みて", "見て"), times: DeclinedCorrections.showLimit, in: &declined)
        XCTAssertEqual(declined.keys.count, DeclinedCorrections.capacity)
    }
}
