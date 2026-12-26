import XCTest
@testable import TsumugiCore

final class ConverterTests: XCTestCase {
    var dict: SystemDictionary!
    var converter: Converter!

    override func setUpWithError() throws {
        dict = try XCTUnwrap(SessionTests.dictionary, SessionTests.missingDictionary)
        converter = Converter(dictionary: dict)
    }

    private func recomputedCost(_ conversion: Conversion, leftRid: UInt16 = 0) -> Int32 {
        var total: Int32 = 0
        var rid = leftRid
        for segment in conversion.segments {
            total += dict.connection(rid: rid, lid: segment.lid) + segment.cost
            rid = segment.rid
        }
        return total + dict.connection(rid: rid, lid: 0)
    }

    private func firstId(where predicate: (UInt16) -> Bool) throws -> UInt16 {
        try XCTUnwrap((0..<UInt16(dict.connDim)).first(where: predicate))
    }

    func testConversionCostIsSegmentCostsPlusConnectionsBetweenSegments() throws {
        for reading in ["きょうはいいてんきですね", "おせわになっております", "2026ねん3がつ", "こうせいをかくにんする"] {
            let best = try XCTUnwrap(converter.convert(reading).first)
            XCTAssertEqual(best.cost, recomputedCost(best), reading)
            for conversion in converter.convert(reading, nbest: 8) {
                XCTAssertEqual(conversion.cost, recomputedCost(conversion), "\(reading) → \(conversion.text)")
            }
            let matched = try XCTUnwrap(converter.cheapestConversion(of: reading, producing: best.text))
            XCTAssertEqual(matched.cost, recomputedCost(matched), reading)
        }
        let leftRid = try firstId { dict.isFunctional($0) }
        let afterParticle = try XCTUnwrap(converter.convert("がっこうにいく", leftRid: leftRid).first)
        XCTAssertEqual(afterParticle.cost, recomputedCost(afterParticle, leftRid: leftRid))
    }

    func testNBestStartsWithTheBestConversion() throws {
        for reading in ["こうせいをかくにんする", "かれのこうえんをきいた", "はし"] {
            let best = try XCTUnwrap(converter.convert(reading).first)
            let ranked = converter.convert(reading, nbest: 5)
            XCTAssertEqual(ranked.first?.cost, best.cost, reading)
            if ranked.count > 1, ranked[1].cost > ranked[0].cost {
                XCTAssertEqual(ranked.first?.text, best.text, reading)
            }
        }
    }

    func testEveryReadingHasAConversionThatKeepsItsReading() throws {
        for reading in ["ぬぬぬぬっっっゃゃ", "ゔぁゔぃゔ", "ゑゐゑゐ", "zqxjv", "@#$%^", "a1b2c3", "ｚｚ", "😀😀", "あ😀zq"] {
            let best = try XCTUnwrap(converter.convert(reading).first, reading)
            XCTAssertEqual(best.reading, reading)
            for conversion in converter.convert(reading, nbest: 5) {
                XCTAssertEqual(conversion.reading, reading)
            }
        }
    }

    func testNonKanaRunCanPassThroughAsOneWord() throws {
        for run in ["zqxjv", "a1b2c3", "@#$%^"] {
            let conversion = try XCTUnwrap(converter.cheapestConversion(of: run, producing: run), run)
            XCTAssertEqual(conversion.text, run)
            XCTAssertEqual(conversion.reading, run)
        }
    }

    func testLatinSpellingNeedsAtLeastTwoKana() {
        XCTAssertNotNil(converter.cheapestConversion(of: "えーあい", producing: "AI"))
        XCTAssertNil(converter.cheapestConversion(of: "ぬ", producing: "Q"))
    }

    func testCheapestConversionCostsTheSameAsTheBestConversionWithThatText() throws {
        for reading in ["きょうはいいてんきですね", "かれのこうえんをきいた"] {
            let best = try XCTUnwrap(converter.convert(reading).first)
            let matched = try XCTUnwrap(converter.cheapestConversion(of: reading, producing: best.text))
            XCTAssertEqual(matched.cost, best.cost, reading)
            XCTAssertEqual(matched.reading, reading)
        }
        XCTAssertNil(converter.cheapestConversion(of: "", producing: "あ"))
        XCTAssertNil(converter.cheapestConversion(of: "あ", producing: ""))
    }

    private func node(_ range: Range<Int>, lid: UInt16, wcost: Int32 = 100, kind: Converter.Kind) -> Converter.Node {
        Converter.Node(start: range.lowerBound, end: range.upperBound, lid: lid, rid: lid, wcost: wcost, kind: kind)
    }

    func testFunctionalWordJoinsThePreviousSegment() throws {
        let unk = dict.unknownId
        let particle = try firstId { dict.isFunctional($0) && !dict.isPrefix($0) }
        XCTAssertFalse(dict.isFunctional(unk))
        let chars = Array("わたしは")
        let segments = converter.groupIntoSegments([
            node(0..<3, lid: unk, wcost: 300, kind: .learned("私")),
            node(3..<4, lid: particle, wcost: 40, kind: .learned("は")),
        ], chars: chars)
        XCTAssertEqual(segments.map(\.surface), ["私は"])
        XCTAssertEqual(segments.first?.reading, "わたしは")
        XCTAssertEqual(segments.first?.lid, unk)
        XCTAssertEqual(segments.first?.rid, particle)
        XCTAssertEqual(segments.first?.cost, 300 + dict.connection(rid: unk, lid: particle) + 40)
        XCTAssertEqual(segments.first?.learned, true)
    }

    func testFunctionalWordStartsTheSegmentWhenNothingPrecedesIt() throws {
        let particle = try firstId { dict.isFunctional($0) && !dict.isPrefix($0) }
        let chars = Array("はし")
        let segments = converter.groupIntoSegments([
            node(0..<1, lid: particle, kind: .learned("は")),
            node(1..<2, lid: particle, kind: .learned("し")),
        ], chars: chars)
        XCTAssertEqual(segments.map(\.surface), ["はし"])
    }

    func testUnknownTextIsNotTreatedAsAFunctionalWord() throws {
        let unk = dict.unknownId
        let particle = try firstId { dict.isFunctional($0) && !dict.isPrefix($0) }
        let chars = Array("わたしは")
        let segments = converter.groupIntoSegments([
            node(0..<3, lid: unk, kind: .learned("私")),
            node(3..<4, lid: particle, kind: .text("は")),
        ], chars: chars)
        XCTAssertEqual(segments.map(\.surface), ["私", "は"])
    }

    func testWordAfterPrefixJoinsThePrefix() throws {
        let unk = dict.unknownId
        let prefix = try firstId { dict.isPrefix($0) && !dict.isFunctional($0) }
        let chars = Array("おちゃ")
        let segments = converter.groupIntoSegments([
            node(0..<1, lid: prefix, kind: .learned("お")),
            node(1..<3, lid: unk, kind: .learned("茶")),
        ], chars: chars)
        XCTAssertEqual(segments.map(\.surface), ["お茶"])
        XCTAssertEqual(segments.first?.lid, prefix)
    }

    func testIndependentWordsStartNewSegments() throws {
        let unk = dict.unknownId
        let chars = Array("がっこうせんせい")
        let segments = converter.groupIntoSegments([
            node(0..<4, lid: unk, kind: .learned("学校")),
            node(4..<8, lid: unk, kind: .learned("先生")),
        ], chars: chars)
        XCTAssertEqual(segments.map(\.surface), ["学校", "先生"])
        XCTAssertEqual(segments.map(\.reading), ["がっこう", "せんせい"])
    }

    func testSingleKanaFragmentsOfUnknownTextStayInOneSegment() throws {
        let unk = dict.unknownId
        let chars = Array("ぬゑぬ")
        let fragments = converter.groupIntoSegments([
            node(0..<1, lid: unk, kind: .text("ぬ")),
            node(1..<2, lid: unk, kind: .text("ゑ")),
            node(2..<3, lid: unk, kind: .text("ぬ")),
        ], chars: chars)
        XCTAssertEqual(fragments.map(\.surface), ["ぬゑぬ"])

        let afterLongerText = converter.groupIntoSegments([
            node(0..<2, lid: unk, kind: .text("ヌヱ")),
            node(2..<3, lid: unk, kind: .text("ぬ")),
        ], chars: chars)
        XCTAssertEqual(afterLongerText.map(\.surface), ["ヌヱ", "ぬ"])

        let afterWord = converter.groupIntoSegments([
            node(0..<1, lid: unk, kind: .learned("奴")),
            node(1..<2, lid: unk, kind: .text("ゑ")),
        ], chars: Array("ぬゑ"))
        XCTAssertEqual(afterWord.map(\.surface), ["奴", "ゑ"])
    }

    func testSegmentCandidatesListDictionaryWordsBeforeLaterConversions() throws {
        var checked = 0
        for reading in ["こうせい", "しんぶんしゃ", "かいぎしつ", "でんわばんごう"] {
            let candidates = converter.segmentCandidates(reading, limit: 1000).map(\.surface)
            let conversions = converter.convert(reading, nbest: 10).map(\.text)
            XCTAssertEqual(Array(candidates.prefix(min(4, conversions.count))), Array(conversions.prefix(4)), reading)
            XCTAssertEqual(Set(candidates).count, candidates.count, reading)
            XCTAssertTrue(candidates.contains(reading), reading)
            XCTAssertTrue(candidates.contains(reading.katakana), reading)
            let words = Set(dict.lookup(reading).map { dict.surface(of: dict.entry($0)) })
            guard let lastWord = candidates.lastIndex(where: { words.contains($0) }) else { continue }
            for text in conversions.dropFirst(4) where !words.contains(text) {
                let index = try XCTUnwrap(candidates.firstIndex(of: text), text)
                XCTAssertGreaterThan(index, lastWord, "\(reading) → \(text)")
                checked += 1
            }
        }
        XCTAssertGreaterThan(checked, 0)
    }
}
