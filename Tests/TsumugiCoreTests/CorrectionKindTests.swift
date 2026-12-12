import XCTest
@testable import TsumugiCore

final class CorrectionKindTests: XCTestCase {
    private func kind(_ reading: String, chose: String, top: String, candidates: [String]? = nil) -> CorrectionKind {
        CorrectionKind.classify(reading: reading, chosen: chose, top: top, candidates: candidates ?? [top, chose])
    }

    func testWidthAndSymbolVariantsAreNotUnknownWords() {
        XCTAssertEqual(kind("2027", chose: "２０２７", top: "2027", candidates: ["2027"]), .width)
        XCTAssertEqual(kind("「」", chose: "[]", top: "「」", candidates: ["「」"]), .width)
    }

    func testSingleCharacterReadingsAreSegmentResizeNoise() {
        XCTAssertEqual(kind("に", chose: "荷", top: "に"), .shortReading)
    }

    func testKanaKanjiSpellingPreferenceIsNotHomophone() {
        XCTAssertEqual(kind("おもって", chose: "おもって", top: "思って"), .spellingPreference)
        XCTAssertEqual(kind("すべて", chose: "全て", top: "すべて"), .spellingPreference)
        XCTAssertEqual(kind("たぶん。", chose: "たぶん。", top: "多分。"), .spellingPreference)
    }

    func testRemainingKinds() {
        XCTAssertEqual(kind("めも", chose: "メモ", top: "目も"), .katakana)
        XCTAssertEqual(kind("せいさん", chose: "精算", top: "清算"), .homophone)
        XCTAssertEqual(kind("せいさん", chose: "製算", top: "清算", candidates: ["清算", "精算"]), .unknownWord)
    }
}
