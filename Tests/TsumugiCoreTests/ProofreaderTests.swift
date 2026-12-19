import XCTest
@testable import TsumugiCore

final class ProofreaderTests: XCTestCase {
    final class FakeScorer: ProofreadScorer {
        static let unlistedLogProbability: Float = -10
        var reconversionOfReading: [String: String] = [:]
        var surfaceLogProbability: [String: Float] = [:]
        var textLogProbability: [String: Float] = [:]
        var reconvertedReadings: [String] = []

        func reconvert(reading: String, leftContext: String, isCancelled: () -> Bool) -> String? {
            if isCancelled() { return nil }
            reconvertedReadings.append(reading)
            return reconversionOfReading[reading]
        }
        func logProbability(surface s: String, reading: String, leftContext: String) -> Float? {
            surfaceLogProbability[s] ?? Self.unlistedLogProbability
        }
        func logProbability(text t: String, leftContext: String) -> Float? {
            textLogProbability[t] ?? Self.unlistedLogProbability
        }
    }

    var scorer: FakeScorer!
    var proofreader: Proofreader!

    override func setUpWithError() throws {
        let dict = try XCTUnwrap(SessionTests.dictionary, SessionTests.missingDictionary)
        scorer = FakeScorer()
        proofreader = Proofreader(converter: Converter(dictionary: dict), scorer: scorer)
        reconvertShiyouritsu(to: "の使用率を見たい", surfaceGain: 8, textGain: 5)
    }

    func reconvertShiyouritsu(to fixed: String, surfaceGain: Float, textGain: Float) {
        scorer.reconversionOfReading["のしようりつをみたい"] = fixed
        scorer.surfaceLogProbability[fixed] = FakeScorer.unlistedLogProbability + surfaceGain
        scorer.textLogProbability[fixed] = FakeScorer.unlistedLogProbability + textGain
    }

    func testReading() {
        XCTAssertEqual(Proofreader.reading(of: "今日は学校に行きました"), "きょうはがっこうにいきました")
        XCTAssertEqual(Proofreader.reading(of: "データを確認する"), "でーたをかくにんする")
    }

    func testHunks() {
        func h(_ a: String, _ b: String) -> [Proofreader.Hunk] { Proofreader.hunks(Array(a), Array(b)) }
        XCTAssertEqual(h("の仕様率を見たい", "の使用率を見たい"), [.init(range: 1..<3, replacement: "使用")])
        XCTAssertEqual(h("vじょうで動く", "v上で動く"), [.init(range: 1..<4, replacement: "上")])
        XCTAssertEqual(h("分に組み込んで下さい", "文に組み込んでください"),
                       [.init(range: 0..<1, replacement: "文"), .init(range: 7..<8, replacement: "くだ")])
        XCTAssertEqual(h("同じ", "同じ"), [])
    }

    func testWordCutOffAtStartOfFieldIsNotChecked() {
        XCTAssertNotNil(proofreader.check("の仕様率を見たい"))
        XCTAssertNil(proofreader.check("の仕様率を見たい", startsMidway: true))
    }

    func testSuggestsHomophoneFix() {
        let c = proofreader.check("前の文です。CPUの仕様率を見たい")
        XCTAssertEqual(c?.from, "の仕様率")
        XCTAssertEqual(c?.to, "の使用率")
        XCTAssertEqual(c?.gain, 8)
    }

    func testCorrectionReplacesFromFixToEndOfText() throws {
        let text = "前の文です。CPUの仕様率を見たい"
        let c = try XCTUnwrap(proofreader.check(text))
        XCTAssertEqual(c.tail, "仕様率を見たい")
        XCTAssertEqual(c.fixedTail, "使用率を見たい")
        XCTAssertTrue(text.hasSuffix(c.tail))
        XCTAssertEqual(String(text.dropLast(c.tail.count)) + c.fixedTail, "前の文です。CPUの使用率を見たい")
    }

    func testSentenceEndingRightBeforeCursorIsStillChecked() {
        XCTAssertNotNil(proofreader.check("CPUの仕様率を見たい。"))
    }

    func testEarlierSentenceIsNotCheckedOnceNextOneStarts() {
        XCTAssertNil(proofreader.check("CPUの仕様率を見たい。次の話です"))
        XCTAssertEqual(scorer.reconvertedReadings, ["つぎのはなしです"])
    }

    func testSurfaceGainAloneIsNotSuggested() {
        reconvertShiyouritsu(to: "の使用率を見たい", surfaceGain: 8, textGain: proofreader.minimumTextGain - 1)
        XCTAssertNil(proofreader.check("CPUの仕様率を見たい"))
    }

    func testSmallGainIsNotSuggested() {
        reconvertShiyouritsu(to: "の使用率を見たい", surfaceGain: proofreader.minimumGain - 1, textGain: 5)
        XCTAssertNil(proofreader.check("CPUの仕様率を見たい"))
    }

    func testCandidatesBelowThresholdKeepTheirGains() {
        reconvertShiyouritsu(to: "の使用率を見たい", surfaceGain: 1, textGain: 0.5)
        XCTAssertNil(proofreader.check("CPUの仕様率を見たい"))
        let all = proofreader.candidates("CPUの仕様率を見たい")
        XCTAssertEqual(all.map(\.to), ["の使用率"])
        XCTAssertEqual(all.first?.gain, 1)
        XCTAssertEqual(all.first?.textGain, 0.5)
    }

    func testIgnoredCorrectionIsNotSuggested() throws {
        let c = try XCTUnwrap(proofreader.check("CPUの仕様率を見たい"))
        XCTAssertNil(proofreader.check("CPUの仕様率を見たい", ignoring: [c.key]))
    }

    func testReconversionThatDoesNotMatchReadingIsRejected() {
        reconvertShiyouritsu(to: "の利用率を見たい", surfaceGain: 9, textGain: 9)
        XCTAssertNil(proofreader.check("CPUの仕様率を見たい"))
    }

    func testUnchangedTextIsNotScoredAgain() {
        _ = proofreader.check("CPUの仕様率を見たい")
        _ = proofreader.check("CPUの仕様率を見たい")
        XCTAssertEqual(scorer.reconvertedReadings.count, 1)
    }

    func testCancelledCheckIsNotCached() {
        XCTAssertNil(proofreader.check("CPUの仕様率を見たい") { true })
        XCTAssertNotNil(proofreader.check("CPUの仕様率を見たい"))
    }

    func assertEditFitsChromiumApps(_ e: CorrectionEdit, before: String, fixed: String,
                                    file: StaticString = #filePath, line: UInt = #line) {
        let borrowed = String(before.suffix(e.extend))
        XCTAssertFalse(e.ranged.isEmpty, "範囲を指定して置き換える文字列が空: \(fixed)", file: file, line: line)
        XCTAssertTrue(e.plain.count == 2 || e.plain.isEmpty, "範囲を指定せずに入れる文字列が 2 文字でも空でもない: \(fixed)",
                      file: file, line: line)
        XCTAssertEqual(e.ranged + e.plain, borrowed + fixed, file: file, line: line)
        XCTAssertFalse(borrowed.contains("\n"), "改行をまたいで借りた: \(fixed)", file: file, line: line)
    }

    func testCorrectionEditShape() {
        for fixed in ["英", "英字", "英字版", "英字版です", "英字版ですね。"] {
            for before in ["", "の", "この", "\nの", "の\n", "😀"] {
                let c = Correction(from: "", to: "", tail: "絵維持", fixedTail: fixed, gain: 1)
                assertEditFitsChromiumApps(c.edit(before: before), before: before, fixed: fixed)
            }
        }
        let one = Correction(from: "", to: "", tail: "絵維持", fixedTail: "英", gain: 1)
        XCTAssertEqual(one.edit(before: "この"), CorrectionEdit(extend: 2, ranged: "こ", plain: "の英"))
        XCTAssertEqual(one.edit(before: "の"), CorrectionEdit(extend: 0, ranged: "英", plain: ""))
        let two = Correction(from: "", to: "", tail: "絵維持", fixedTail: "英字", gain: 1)
        XCTAssertEqual(two.edit(before: "この"), CorrectionEdit(extend: 1, ranged: "の", plain: "英字"))
        XCTAssertEqual(two.edit(before: ""), CorrectionEdit(extend: 0, ranged: "英字", plain: ""))
        let long = Correction(from: "", to: "", tail: "絵維持", fixedTail: "英字版です", gain: 1)
        XCTAssertEqual(long.edit(before: "この"), CorrectionEdit(extend: 0, ranged: "英字版", plain: "です"))
    }

    func testCorrectionRewritingLearnedTermIsNotSuggested() {
        XCTAssertNotNil(proofreader.check("CPUの仕様率を見たい"))
        XCTAssertNil(proofreader.check("CPUの仕様率を見たい", keeping: ["仕様率"]))
    }

    func testUnrelatedLearnedTermsDoNotBlockCorrection() {
        XCTAssertNotNil(proofreader.check("CPUの仕様率を見たい", keeping: ["見たい会", "CPU"]))
    }

    func testChangedRangeCoversOnlyRewrittenCharacters() {
        let text = "CPUの仕様率を見たい"
        let c = Correction(from: "の仕様率", to: "の使用率", tail: "仕様率を見たい", fixedTail: "使用率を見たい", gain: 1)
        let range = c.changedRange(in: text)
        XCTAssertEqual(range, 4..<6)
        XCTAssertEqual(range.map { String(Array(text)[$0]) }, "仕様")
        XCTAssertTrue(c.touches(["仕様率"], in: text))
        XCTAssertFalse(c.touches(["見たい"], in: text))
    }

    func testInsertionTouchesTermOnlyWhenInsertedInsideIt() {
        let text = "昨日行きした"
        let insert = Correction(from: "行きた", to: "行きまた", tail: "した", fixedTail: "ました", gain: 1)
        XCTAssertEqual(insert.changedRange(in: text)?.isEmpty, true)
        XCTAssertTrue(insert.touches(["行きした"], in: text))
        XCTAssertFalse(insert.touches(["昨日行き"], in: text))
    }
}
