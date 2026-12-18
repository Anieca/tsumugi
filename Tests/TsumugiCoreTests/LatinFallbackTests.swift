import XCTest
@testable import TsumugiCore

///
final class LatinFallbackTests: XCTestCase {
    var user: UserModel!
    var converter: Converter!
    var lexicon: LatinLexicon!
    var segmenter: MixedSegmenter!
    var session: Session!
    var commits: [String] = []

    override func setUpWithError() throws {
        let dict = try XCTUnwrap(SessionTests.dictionary, SessionTests.missingDictionary)
        user = UserModel(fileURL: nil)
        converter = Converter(dictionary: dict, userModel: user)
        (session, lexicon, segmenter) = makeSession(presets: true)
        commits = []
    }

    func testAmbiguousPresetNeedsExplicitSelection() {
        let word = "time"
        XCTAssertTrue(LatinLexicon.presets.contains(word))
        XCTAssertTrue(segmenter.isWordLike(word))
        XCTAssertNil(segmenter.plan(raw: word, final: true))
        XCTAssertEqual(segmenter.plan(raw: word, pins: [0..<4], final: true)?.pieces.first?.text, word)
        lexicon.learn(word, weight: 4)
        XCTAssertEqual(segmenter.plan(raw: word, final: true)?.pieces.first?.text, word)
    }

    private func makeSession(presets: Bool) -> (Session, LatinLexicon, MixedSegmenter) {
        let lexicon = LatinLexicon(fileURL: nil)
        let segmenter = MixedSegmenter(converter: converter, lexicon: lexicon)
        segmenter.usesPresets = presets
        let s = Session(converter: converter, userModel: user)
        s.predictionEnabled = false
        s.mixed = segmenter
        s.onCommit = { [unowned self] in self.commits.append($0) }
        return (s, lexicon, segmenter)
    }

    private func type(_ text: String, into s: Session? = nil) { for c in text { (s ?? session).handle(.char(c)) } }

    @discardableResult
    private func choose(_ surface: String, in s: Session? = nil, file: StaticString = #filePath, line: UInt = #line) -> Bool {
        let s = s ?? session!
        guard let i = s.view.candidates.firstIndex(of: surface) else {
            XCTFail("候補に \(surface) がない: \(s.view.candidates)", file: file, line: line)
            return false
        }
        for _ in 0..<60 where s.view.candidateIndex != i { s.handle(.space) }
        return true
    }

    private func keys(_ s: Session, _ r: Range<Int>) -> String { String(Array(s.rawKeys)[r]) }

    private static func chars(_ text: String) -> [Key] { text.map(Key.char) }

    func testKeyRangesTileTheInput() throws {
        let typed: [String] = [
            "main", "kitte", "konnnichiha", "kon'ya", "ko-hi-", "kyakka", "Tabdenaosu", "NYryokou",
            "dskdesu", "maindesu", "konomainwo", "sinbun", "gakkou", "uvxwotukau",
        ]
        let retyped: [(before: String, after: String)] = [("mainx", "desu"), ("kya", "a"), ("ds", "e")]
        let cases: [[Key]] = typed.map(Self.chars) + retyped.map { Self.chars($0.before) + [Key.backspace] + Self.chars($0.after) }
        for ops in cases {
            (session, _, _) = makeSession(presets: true)
            for k in ops { session.handle(k) }
            session.handle(.space)
            let label = session.rawKeys
            let own = Array(session.selectionSegments.dropFirst(session.ownSegmentStart))
            let ranges = try XCTUnwrap(session.ownKeyRanges(), "区間が取れない: \(label)")
            XCTAssertEqual(ranges.count, own.count, label)
            var at = 0
            for r in ranges {
                XCTAssertEqual(r.lowerBound, at, "欠けか重なり: \(label) \(ranges)")
                XCTAssertGreaterThanOrEqual(r.upperBound, r.lowerBound, label)
                at = r.upperBound
            }
            XCTAssertEqual(at, session.rawKeys.count, "打鍵列の終わりまで届かない: \(label) \(ranges)")
            for (seg, r) in zip(own, ranges) where seg.reading.contains(where: \.isKana) {
                var c = Composer()
                for ch in keys(session, r) { c.input(ch) }
                c.flush()
                XCTAssertEqual(c.kana, seg.reading, "\(label): 区間 \(r) の打鍵が読みにならない")
            }
        }
    }

    func testEveryLetterSegmentOffersItsKeys() throws {
        var inputs = Self.corpusKeys()
        var rng = SystemRandomNumberGenerator.Seeded(seed: 7)
        let letters = Array("aiueoaiueokstnhmyrwgzdbpnfjcxl")
        for _ in 0..<150 {
            inputs.append(String((0..<Int.random(in: 3...16, using: &rng)).map { _ in letters.randomElement(using: &rng)! }))
        }
        for presets in [true, false] {
            var checked = 0
            for raw in inputs {
                (session, _, _) = makeSession(presets: presets)
                type(raw)
                session.handle(.space)
                guard session.view.candidates.count > 0, let ranges = session.ownKeyRanges() else {
                    XCTFail("区間が取れない: \(raw)")
                    continue
                }
                for (i, r) in ranges.enumerated() where !r.isEmpty {
                    for _ in 0..<60 where session.view.focus != session.ownSegmentStart + i { session.handle(.right) }
                    let want = keys(session, r)
                    if !session.view.candidates.contains(where: { $0.trimmingCharacters(in: .whitespaces).contains(want) }) {
                        XCTFail("\(raw) (単語表 \(presets)): \(i) 番目の文節に \(want) がない: \(session.view.candidates)")
                    }
                    checked += 1
                }
            }
            XCTAssertGreaterThan(checked, 200)
        }
    }

    func testMainAlone() {
        type("main")
        session.handle(.space)
        XCTAssertEqual(session.view.segments, ["マイン"])
        choose("main")
        XCTAssertEqual(session.view.segments, ["main"])
        session.handle(.enter)
        XCTAssertEqual(commits, ["main"])
    }

    func testMainDesu() {
        type("maindesu")
        session.handle(.space)
        choose("mainです")
        XCTAssertEqual(session.view.segments, ["main", "です"])
        session.handle(.enter)
        XCTAssertEqual(commits, ["mainです"])
    }

    func testWordInLaterSegment() {
        type("konomainwo")
        session.handle(.space)
        XCTAssertEqual(session.view.segments.first, "この")
        XCTAssertFalse(session.view.candidates.contains { $0.contains("main") }, "「この」の候補に main を出さない")
        session.handle(.right)
        choose("mainを")
        XCTAssertEqual(session.view.segments.joined(), "このmainを")
        XCTAssertEqual(session.view.segments[session.view.focus!], "main", "選んだ英字の文節にいる")
        session.handle(.enter)
        XCTAssertEqual(commits, ["このmainを"])
    }

    func testWordAcrossSegmentBoundary() {
        type("maindesu")
        session.handle(.space)
        for _ in 0..<60 where session.selectionSegments[session.view.focus!].reading != "まい" { session.handle(.shiftLeft) }
        XCTAssertEqual(session.view.segments.count, 2)
        choose("main")
        XCTAssertEqual(session.view.segments, ["main", "です"])
    }

    func testTwoWordsInTurn() {
        type("mainnomode")
        session.handle(.space)
        XCTAssertFalse(session.view.segments.contains("main"))
        let first = session.latinCandidateSpans.first { $0.value == 0..<4 }?.key
        XCTAssertNotNil(first, "main の候補がない: \(session.view.candidates)")
        if let first { choose(session.view.candidates[first]) }
        XCTAssertEqual(session.view.segments.first, "main")
        var shown: String?
        for _ in 0..<session.view.segments.count where shown == nil {
            session.handle(.right)
            shown = session.latinCandidateSpans.first { $0.value == 6..<10 }.map { session.view.candidates[$0.key] }
        }
        XCTAssertNotNil(shown, "mode の候補がない")
        if let shown { choose(shown) }
        session.handle(.enter)
        XCTAssertEqual(commits.last?.hasPrefix("main"), true)
        XCTAssertEqual(commits.last?.hasSuffix("mode"), true)
    }

    func testEscapeAfterChoosingRestores() {
        type("maindesu")
        let before = session.view.markedText
        session.handle(.space)
        choose("mainです")
        session.handle(.escape)
        XCTAssertEqual(session.view.markedText, before)
        XCTAssertEqual(session.pinnedRanges, [])
        session.handle(.space)
        XCTAssertNotEqual(session.view.segments.first, "main")
    }

    func testKnownWordBeforeItsFragmentAcrossSegments() throws {
        for (raw, word, fragment) in [("footosimasu", "foo", "fo"), ("undefineddekakunin", "undefined", "un")] {
            (session, _, _) = makeSession(presets: true)
            type(raw)
            session.handle(.space)
            let candidates = session.view.candidates
            let whole = try XCTUnwrap(candidates.firstIndex(of: word), raw)
            let part = try XCTUnwrap(candidates.firstIndex(of: fragment), raw)
            XCTAssertLessThan(whole, part)
            choose(word)
            XCTAssertEqual(session.view.segments.first, word)
        }
    }

    func testPresetAcrossKanaBoundaryCanBeTaught() {
        type("footosimasu")
        session.handle(.space)
        choose("foo")
        session.handle(.enter)
        XCTAssertEqual(commits.last, "fooとします")
        type("footosimasu")
        XCTAssertEqual(session.view.segments.first, "foo")
    }

    func testChoosingLearnsAndKanaRejects() {
        type("maindesu")
        session.handle(.space)
        choose("mainです")
        session.handle(.enter)
        XCTAssertEqual(lexicon.lookup("main")?.count, 2, "自分で示した語として覚える")
        type("maindesu")
        XCTAssertEqual(session.view.segments.first, "main")
        session.handle(.space)
        choose("マイン")
        session.handle(.enter)
        XCTAssertNil(lexicon.lookup("main"))
        type("maindesu")
        XCTAssertNotEqual(session.view.segments.first, "main")
    }

    func testKeysAsTypedAtEndOfFirstPage() throws {
        type("main")
        session.handle(.space)
        XCTAssertGreaterThan(session.view.candidates.count, 9)
        XCTAssertEqual(session.view.candidates[8], "main")

        (session, _, _) = makeSession(presets: true)
        type("konomainwo")
        session.handle(.space)
        session.handle(.right)
        XCTAssertEqual(session.view.candidates[8], "mainwo")
        let word = try XCTUnwrap(session.view.candidates.firstIndex(of: "mainを"))
        XCTAssertGreaterThan(word, 8)
    }

    func testKeysAsTypedAtEndOfShortList() throws {
        type("wokatte")
        session.handle(.space)
        let i = try XCTUnwrap(session.view.candidates.firstIndex(of: "wo"))
        XCTAssertLessThan(i, 9)
        XCTAssertEqual(session.latinCandidateSpans[i], 0..<2)
    }

    func testTopCandidatesUnchanged() {
        var inputs = Self.corpusKeys()
        inputs += ["kyouhaiitenkidesune", "sakewonomu", "takewokiru", "kanadeutu"]
        for raw in inputs {
            (session, _, _) = makeSession(presets: true)
            let plain = Session(converter: converter, userModel: user)
            plain.predictionEnabled = false
            type(raw)
            type(raw, into: plain)
            session.handle(.space)
            plain.handle(.space)
            guard session.view.segments == plain.view.segments else { continue }
            for i in 0..<session.view.segments.count {
                for _ in 0..<60 where session.view.focus != i { session.handle(.right) }
                for _ in 0..<60 where plain.view.focus != i { plain.handle(.right) }
                let before = plain.view.candidates, after = session.view.candidates
                XCTAssertEqual(Array(after.prefix(min(8, before.count))), Array(before.prefix(8)), "\(raw) \(i)")
                var rest = after[...]
                for c in before {
                    guard let k = rest.firstIndex(of: c) else { XCTFail("\(raw) \(i): \(c) が消えた"); break }
                    rest = rest[(k + 1)...]
                }
                if let ranges = session.ownKeyRanges() {
                    for (k, span) in session.latinCandidateSpans where k < 9 {
                        XCTAssertEqual(span, ranges[i], "\(raw) \(i): \(session.view.candidates[k])")
                    }
                }
            }
        }
    }

    func testNoLatinForHeldOrDirect() {
        type("main")
        session.handle(.space)
        session.handle(.char("w"))
        type("o")
        session.handle(.space)
        session.handle(.left)
        XCTAssertEqual(session.view.focus, 0)
        XCTAssertFalse(session.view.candidates.contains { $0.contains(where: { $0.isASCII && $0.isLetter }) }, "\(session.view.candidates)")

        let (s, _, _) = makeSession(presets: true)
        s.setDirectInput(true)
        type("main", into: s)
        XCTAssertEqual(s.view.candidates, [])
        XCTAssertTrue(s.latinCandidateSpans.isEmpty)
    }

    func testLoadingCandidatesIsFast() {
        let raw = String(Self.corpusKeys().joined().prefix(60))
        type(raw)
        let start = Date()
        session.handle(.space)
        for _ in 0..<session.view.segments.count { session.handle(.right) }
        let elapsed = Date().timeIntervalSince(start)
        XCTAssertLessThan(elapsed, 0.5, "\(raw): \(elapsed)s")
    }

    func testChoosingEqualsLatinKey() throws {
        for (raw, word) in [("maindesu", "main"), ("konomainwo", "main"), ("mainnomode", "main")] {
            let lo = try XCTUnwrap(raw.range(of: word)).lowerBound.utf16Offset(in: raw)
            let r = lo..<(lo + word.count)

            let (a, lexA, _) = makeSession(presets: true)
            type(raw, into: a)
            a.handle(.space)
            var found = false
            for _ in 0..<a.view.segments.count where !found {
                if let i = a.latinCandidateSpans.first(where: { $0.value == r })?.key {
                    for _ in 0..<60 where a.view.candidateIndex != i { a.handle(.space) }
                    found = true
                } else {
                    a.handle(.right)
                }
            }
            XCTAssertTrue(found, "\(raw): \(r) を指定する候補がない")

            let (b, lexB, _) = makeSession(presets: true)
            type(String(raw.prefix(r.upperBound)), into: b)
            for _ in 0..<12 where b.pinnedRanges.last != r { b.handle(.latin) }
            XCTAssertEqual(b.pinnedRanges.last, r, "\(raw): 英数キーで \(r) にならない")
            type(String(raw.dropFirst(r.upperBound)), into: b)
            b.handle(.space)

            XCTAssertEqual(a.selectionSegments.map(\.surface), b.selectionSegments.map(\.surface), raw)
            XCTAssertEqual(a.selectionSegments.map(\.reading), b.selectionSegments.map(\.reading), raw)
            XCTAssertEqual(a.pinnedRanges, b.pinnedRanges, raw)
            a.handle(.enter)
            b.handle(.enter)
            XCTAssertEqual(a.lastCommittedReading, b.lastCommittedReading, raw)
            XCTAssertEqual(lexA.lookup(word)?.count, lexB.lookup(word)?.count, "\(raw): 学習の重み")
            XCTAssertNotNil(lexA.lookup(word), raw)
        }
    }

    static func corpusKeys() -> [String] {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        guard let text = try? String(contentsOf: root.appendingPathComponent("Tools/eval/corpus.tsv"), encoding: .utf8) else { return [] }
        var out: [String] = []
        for line in text.split(separator: "\n") where !line.hasPrefix("#") {
            let cols = line.split(separator: "\t")
            guard cols.count == 2 else { continue }
            for part in Romaji.keys(for: String(cols[1])).split(whereSeparator: { !($0.isASCII && $0.isLetter) }) where part.count >= 2 {
                out.append(String(part))
            }
        }
        return out
    }
}

extension SystemRandomNumberGenerator {
    struct Seeded: RandomNumberGenerator {
        var state: UInt64
        init(seed: UInt64) { state = seed }
        mutating func next() -> UInt64 {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            return state
        }
    }
}
