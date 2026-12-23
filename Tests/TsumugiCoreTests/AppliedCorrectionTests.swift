import XCTest
@testable import TsumugiCore

final class AppliedCorrectionTests: XCTestCase {
    private let fix = Correction(from: "仕様", to: "使用", tail: "仕様率", fixedTail: "使用率", gain: 1)
    private let tailStart = 10
    private var caretAfterFixedTail: Int { tailStart + 3 }

    func testCaretAfterTheFixedTailWithTheFixedTextIsSuccess() {
        XCTAssertEqual(fix.checkApplied(tailStart: tailStart, caret: caretAfterFixedTail, readBack: "使用率"),
                       AppliedCorrectionCheck(landed: true, report: .success))
    }

    func testTextAppendedInsteadOfReplacedFailsByPositionThoughItsEndMatches() {
        XCTAssertEqual(fix.checkApplied(tailStart: tailStart, caret: caretAfterFixedTail + 3, readBack: "使用率"),
                       AppliedCorrectionCheck(landed: false, report: .failure))
    }

    func testOtherTextAtTheRightPositionFails() {
        XCTAssertEqual(fix.checkApplied(tailStart: tailStart, caret: caretAfterFixedTail, readBack: "仕様率"),
                       AppliedCorrectionCheck(landed: false, report: .failure))
    }

    func testUnreadableTextIsJudgedByPositionAloneAndReportedAsUnknown() {
        XCTAssertEqual(fix.checkApplied(tailStart: tailStart, caret: caretAfterFixedTail, readBack: nil),
                       AppliedCorrectionCheck(landed: true, report: .unknown))
        XCTAssertEqual(fix.checkApplied(tailStart: tailStart, caret: caretAfterFixedTail + 1, readBack: nil),
                       AppliedCorrectionCheck(landed: false, report: .failure))
    }

    func testUnknownCaretIsNotLandedAndReportedAsUnknown() {
        XCTAssertEqual(fix.checkApplied(tailStart: tailStart, caret: nil, readBack: nil),
                       AppliedCorrectionCheck(landed: false, report: .unknown))
    }

    func testPositionCountsUTF16UnitsLikeTheTextClient() {
        let surrogate = Correction(from: "吉", to: "𠮷", tail: "吉野家", fixedTail: "𠮷野家", gain: 1)
        XCTAssertEqual(surrogate.checkApplied(tailStart: 0, caret: 4, readBack: "𠮷野家").report, .success)
        XCTAssertEqual(surrogate.checkApplied(tailStart: 0, caret: 3, readBack: nil).report, .failure)
    }
}
