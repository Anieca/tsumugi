import XCTest
@testable import TsumugiCore

final class GrammarCheckerTests: XCTestCase {
    final class PreferredSentenceScorer: TextScorer {
        var good: [Character]
        var widensSpacesLikeZenz = false
        init(good: String) { self.good = Array(good) }

        func tokens(text: String, leftContext: String, alternatives: Int) -> [ScoredToken] {
            var j = 0
            return text.map { c in
                let c: Character = widensSpacesLikeZenz && c == " " ? "\u{3000}" : c
                let expected = widensSpacesLikeZenz && j < good.count && good[j] == " " ? "\u{3000}" : (j < good.count ? String(good[j]) : "。")
                let ok = String(c) == expected
                if ok { j += 1 }
                return ScoredToken(text: String(c), probability: ok ? 0.5 : 0.001, alternatives: [(expected, 0.5)])
            }
        }

        func logProbability(text: String, leftContext: String) -> Float? {
            tokens(text: text, leftContext: leftContext, alternatives: 1).reduce(Float(0)) { $0 + log($1.probability) }
        }
    }

    func check(_ text: String, good: String) -> Correction? {
        GrammarChecker(scorer: PreferredSentenceScorer(good: good)).check(text)
    }

    func testRemovesDuplicatedParticle() {
        let c = check("今日は会議をを開きます", good: "今日は会議を開きます")
        XCTAssertEqual(c?.tail, "を開きます")
        XCTAssertEqual(c?.fixedTail, "開きます")
    }

    func testRemovesRepeatedWords() {
        let c = check("設定を変更するすることができます", good: "設定を変更することができます")
        XCTAssertEqual(c.map { String("設定を変更するすることができます".dropLast($0.tail.count)) + $0.fixedTail }, "設定を変更することができます")
    }

    func testFillsDroppedCharacter() {
        let c = check("東京に行きした", good: "東京に行きました")
        XCTAssertEqual(c?.tail, "した")
        XCTAssertEqual(c?.fixedTail, "ました")
    }

    func testSwapsParticle() {
        let c = check("彼は学校を行ったよ", good: "彼は学校に行ったよ")
        XCTAssertEqual(c?.fixedTail, "に行ったよ")
    }

    func testDoesNotSwapNonParticleCharacter() {
        XCTAssertNil(check("明日までに提出しまう。", good: "明日までに提出します。"))
    }

    func testChecksSentenceWithHalfWidthSpace() {
        let scorer = PreferredSentenceScorer(good: "diff で実際の差分を見ます")
        scorer.widensSpacesLikeZenz = true
        let c = GrammarChecker(scorer: scorer).check("diff で実際のの差分を見ます")
        XCTAssertEqual(c?.tail, "の差分を見ます")
        XCTAssertEqual(c?.fixedTail, "差分を見ます")
    }

    func testFlaggedRangeAlsoSuspectsTheTokensOnEitherSide() {
        let checker = GrammarChecker(scorer: PreferredSentenceScorer(good: "東京に行きました"))
        checker.suspectCharacterRanges = { _ in [4..<5] }
        XCTAssertEqual(checker.check("東京に行きした")?.fixedTail, "ました")
        checker.suspectCharacterRanges = { _ in [3..<4] }
        XCTAssertNil(checker.check("東京に行きした"))
    }

    func testFlaggedRangesReplaceUnlikelyTokensUnlessBothAreAsked() {
        let checker = GrammarChecker(scorer: PreferredSentenceScorer(good: "今日は会議を開きます"))
        checker.suspectCharacterRanges = { _ in [] }
        XCTAssertNil(checker.check("今日は会議をを開きます"))
        checker.alsoSuspectUnlikelyTokens = true
        XCTAssertEqual(checker.check("今日は会議をを開きます")?.fixedTail, "開きます")
    }

    func testDoesNotRewriteKeptWord() {
        let checker = GrammarChecker(scorer: PreferredSentenceScorer(good: "今日は会議を開きます"))
        XCTAssertNil(checker.check("今日は会議をを開きます", keeping: ["を開き"]))
        XCTAssertEqual(checker.check("今日は会議をを開きます", keeping: ["会議を"])?.fixedTail, "開きます")
    }

    func testTextStartingMidwayLeavesItsFirstCharactersAlone() {
        let checker = GrammarChecker(scorer: PreferredSentenceScorer(good: "ひとりで行きます"))
        XCTAssertEqual(checker.check("ひひとりで行きます")?.fixedTail, "とりで行きます")
        XCTAssertNil(checker.check("ひひとりで行きます", startsMidway: true))
    }

    func testDoesNotSwapLastParticleBeforeTheSentenceEnds() {
        XCTAssertNil(check("彼は学校を", good: "彼は学校に"))
        XCTAssertEqual(check("彼は学校を。", good: "彼は学校に。")?.fixedTail, "に。")
    }

    func testDoesNotInsertAfterLatinLetters() {
        XCTAssertNil(check("Macした", good: "Macました"))
    }

    func testLeavesNaturalSentenceAlone() {
        XCTAssertNil(check("今日は会議を開きます", good: "今日は会議を開きます"))
    }
}
