import XCTest
@testable import TsumugiCore

/// かなになった文節から英字へ戻せること (英字 → かな と対称に)。
///
/// 英字にするかどうかは費用の比べ合いなので、かなが勝つ英単語 (main → マイン) は必ず出る。
/// そのとき、文節が覚えている打鍵の区間から、打ったとおりの英字と、その中の英単語らしい部分を候補に出す。
/// 選ぶと英数キーで区間を指定したのと同じになる。
final class LatinFallbackTests: XCTestCase {
    var user: UserModel!
    var converter: Converter!
    var lexicon: LatinLexicon!
    var segmenter: MixedSegmenter!
    var session: Session!
    var commits: [String] = []

    override func setUpWithError() throws {
        let dict = try XCTUnwrap(SessionTests.dictionary, "build/system.dict がありません")
        user = UserModel(fileURL: nil)
        converter = Converter(dictionary: dict, userModel: user)
        (session, lexicon, segmenter) = makeSession(systemWords: true)
        commits = []
    }

    /// 語彙なしのセッション。
    private func makeSession(systemWords: Bool) -> (Session, LatinLexicon, MixedSegmenter) {
        let lexicon = LatinLexicon(fileURL: nil)
        let segmenter = MixedSegmenter(converter: converter, lexicon: lexicon)
        segmenter.usesSystemWords = systemWords
        let s = Session(converter: converter, userModel: user)
        s.predictionEnabled = false
        s.mixed = segmenter
        s.onCommit = { [unowned self] in self.commits.append($0) }
        return (s, lexicon, segmenter)
    }

    private func type(_ text: String, into s: Session? = nil) { for c in text { (s ?? session).handle(.char(c)) } }

    /// いま見ている文節の候補のうち、表記が surface のものを選ぶ (Space で順に進める)。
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

    /// 打鍵列 raw のうち、range の部分。
    private func keys(_ s: Session, _ r: Range<Int>) -> String { String(Array(s.rawKeys)[r]) }

    // MARK: 不変条件: 打鍵の区間の写像

    /// 文節ごとの打鍵の区間をつなぐと、打鍵列そのものになる (欠けも重なりも順序の入れ替わりもない)。
    /// かなの文節は、その区間の打鍵がその文節の読みになる。
    func testKeyRangesTileTheInput() throws {
        let cases: [[Key]] = [
            "main", "kitte", "konnnichiha", "kon'ya", "ko-hi-", "kyakka", "Tabdenaosu", "NYryokou",
            "dskdesu", "maindesu", "konomainwo", "sinbun", "gakkou", "uvxwotukau",
        ].map { $0.map { Key.char($0) } } + [
            "mainx".map { Key.char($0) } + [.backspace] + "desu".map { Key.char($0) },
            "kya".map { Key.char($0) } + [.backspace] + "a".map { Key.char($0) },
            "ds".map { Key.char($0) } + [.backspace] + "e".map { Key.char($0) },
        ]
        for ops in cases {
            (session, _, _) = makeSession(systemWords: true)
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

    // MARK: 不変条件: 到達できる

    /// 英字だけを打ったなら、どの文節の候補にも、その文節の打ったとおりの英字がある。
    /// 隣も英字なら、空白なしで続く英字は 1 語になる決まりなので、その語の一部として出ればよい (no + ekggp… → noekggp…)。
    func testEveryLetterSegmentOffersItsKeys() throws {
        var inputs = Self.corpusKeys()
        var rng = SystemRandomNumberGenerator.Seeded(seed: 7)
        let letters = Array("aiueoaiueokstnhmyrwgzdbpnfjcxl")
        for _ in 0..<150 {
            inputs.append(String((0..<Int.random(in: 3...16, using: &rng)).map { _ in letters.randomElement(using: &rng)! }))
        }
        for systemWords in [true, false] {
            var checked = 0
            for raw in inputs {
                (session, _, _) = makeSession(systemWords: systemWords)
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
                        XCTFail("\(raw) (単語表 \(systemWords)): \(i) 番目の文節に \(want) がない: \(session.view.candidates)")
                    }
                    checked += 1
                }
            }
            XCTAssertGreaterThan(checked, 200)
        }
    }

    // MARK: 場面 (語彙なし)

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

    /// 英単語のある文節に移って選ぶ (先頭の文節に付け替えない)。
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

    /// 文節の境目をまたぐ英単語 (まい｜んです の main)。
    func testWordAcrossSegmentBoundary() {
        type("maindesu")
        session.handle(.space)
        for _ in 0..<60 where session.selectionSegments[session.view.focus!].reading != "まい" { session.handle(.shiftLeft) }
        XCTAssertEqual(session.view.segments.count, 2)
        choose("main")
        XCTAssertEqual(session.view.segments, ["main", "です"])
    }

    /// 英単語を 2 つ、順に選ぶ。
    func testTwoWordsInTurn() {
        type("mainnomode")
        session.handle(.space)
        XCTAssertFalse(session.view.segments.contains("main"))
        // 「まいん｜おもで」の n は「ん」の単位をまたぐ (nn)。main を選ぶと「main｜のも｜で」に切り直す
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

    /// 英字を選んだあと Esc で、選ぶ前 (候補選択に入る前) に戻る。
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

    /// 選んで確定した語は、次から自動で英字になる。そのあとかなを選び直せば、また英字にしにくくなる。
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

    /// 打ったとおりの英字は、費用によらず最初のページの最後 (9 番目) にある。それ自体が英単語でも (main) 同じ。
    /// 文節の中の英単語らしい部分 (mainwo の main) は、そのあとに出す。
    func testKeysAsTypedAtEndOfFirstPage() throws {
        type("main")
        session.handle(.space)
        XCTAssertGreaterThan(session.view.candidates.count, 9)
        XCTAssertEqual(session.view.candidates[8], "main")

        (session, _, _) = makeSession(systemWords: true)
        type("konomainwo")
        session.handle(.space)
        session.handle(.right)
        XCTAssertEqual(session.view.candidates[8], "mainwo")
        let word = try XCTUnwrap(session.view.candidates.firstIndex(of: "mainを"))
        XCTAssertGreaterThan(word, 8)
    }

    /// 候補が 9 つに満たない文節では、打ったとおりの英字は末尾にある。
    func testKeysAsTypedAtEndOfShortList() throws {
        type("wokatte")
        session.handle(.space)
        let i = try XCTUnwrap(session.view.candidates.firstIndex(of: "wo"))
        XCTAssertLessThan(i, 9)
        XCTAssertEqual(session.latinCandidateSpans[i], 0..<2)
    }

    // MARK: 非退行

    /// 日本語の文では、上位 8 つの候補は英字まじりを見分けないときと変わらない (9 番目は打ったとおりの英字)。
    /// OS の単語表にたまたまある綴り (てんきで|sune、さけ|sake) の英字は、最初のページに出さない。
    func testTopCandidatesUnchanged() {
        var inputs = Self.corpusKeys()
        inputs += ["kyouhaiitenkidesune", "sakewonomu", "takewokiru", "kanadeutu"]
        for raw in inputs {
            (session, _, _) = makeSession(systemWords: true)
            let plain = Session(converter: converter, userModel: user)
            plain.predictionEnabled = false
            type(raw)
            type(raw, into: plain)
            session.handle(.space)
            plain.handle(.space)
            guard session.view.segments == plain.view.segments else { continue }   // 切り分けで英字になったものは比べない
            for i in 0..<session.view.segments.count {
                for _ in 0..<60 where session.view.focus != i { session.handle(.right) }
                for _ in 0..<60 where plain.view.focus != i { plain.handle(.right) }
                // 上位は変わらず、元の候補はすべて同じ順に残る (違いは足したものだけ)
                let before = plain.view.candidates, after = session.view.candidates
                XCTAssertEqual(Array(after.prefix(min(8, before.count))), Array(before.prefix(8)), "\(raw) \(i)")
                var rest = after[...]
                for c in before {
                    guard let k = rest.firstIndex(of: c) else { XCTFail("\(raw) \(i): \(c) が消えた"); break }
                    rest = rest[(k + 1)...]
                }
                // 最初のページに足した英字の候補は、その文節の打鍵そのもの (英単語らしい区間の候補は後ろ)
                if let ranges = session.ownKeyRanges() {
                    for (k, span) in session.latinCandidateSpans where k < 9 {
                        XCTAssertEqual(span, ranges[i], "\(raw) \(i): \(session.view.candidates[k])")
                    }
                }
            }
        }
    }

    /// 残しておいた変換と、英数の直接入力には、英字の候補を出さない。
    func testNoLatinForHeldOrDirect() {
        type("main")
        session.handle(.space)
        session.handle(.char("w"))   // 「マイン」を残して続けて打つ
        type("o")
        session.handle(.space)
        session.handle(.left)
        XCTAssertEqual(session.view.focus, 0)
        XCTAssertFalse(session.view.candidates.contains { $0.contains(where: { $0.isASCII && $0.isLetter }) }, "\(session.view.candidates)")

        let (s, _, _) = makeSession(systemWords: true)
        s.setDirectInput(true)
        type("main", into: s)
        XCTAssertEqual(s.view.candidates, [])
        XCTAssertTrue(s.latinCandidateSpans.isEmpty)
    }

    /// 長い入力でも、候補の読み込みは速い。
    func testLoadingCandidatesIsFast() {
        let raw = String(Self.corpusKeys().joined().prefix(60))
        type(raw)
        let start = Date()
        session.handle(.space)
        for _ in 0..<session.view.segments.count { session.handle(.right) }
        let elapsed = Date().timeIntervalSince(start)
        XCTAssertLessThan(elapsed, 0.5, "\(raw): \(elapsed)s")
    }

    // MARK: 等価性: 候補で選ぶ ≡ 英数キーで指定する

    /// 区間 r の英字を候補で選んだ状態と、同じ r を英数キーで指定した状態は、文節・指定・学習の重みまで同じ。
    func testChoosingEqualsLatinKey() throws {
        for (raw, word) in [("maindesu", "main"), ("konomainwo", "main"), ("mainnomode", "main")] {
            let lo = try XCTUnwrap(raw.range(of: word)).lowerBound.utf16Offset(in: raw)
            let r = lo..<(lo + word.count)

            // A: 候補で選ぶ
            let (a, lexA, _) = makeSession(systemWords: true)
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

            // B: 英数キーで指定する (語のはじまりが r になるまで押す)
            let (b, lexB, _) = makeSession(systemWords: true)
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

    // MARK: 入力

    /// 評価用コーパス (Tools/eval/corpus.tsv) の読みを、英字だけの打鍵列にしたもの。
    static func corpusKeys() -> [String] {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        guard let text = try? String(contentsOf: root.appendingPathComponent("Tools/eval/corpus.tsv"), encoding: .utf8) else { return [] }
        var out: [String] = []
        for line in text.split(separator: "\n") where !line.hasPrefix("#") {
            let cols = line.split(separator: "\t")
            guard cols.count == 2 else { continue }
            // 句読点で区切り、英字だけの打鍵列にする
            for part in Romaji.keys(for: String(cols[1])).split(whereSeparator: { !($0.isASCII && $0.isLetter) }) where part.count >= 2 {
                out.append(String(part))
            }
        }
        return out
    }
}

extension SystemRandomNumberGenerator {
    /// 種を固定した乱数 (テストを再現できるように)。
    struct Seeded: RandomNumberGenerator {
        var state: UInt64
        init(seed: UInt64) { state = seed }
        mutating func next() -> UInt64 {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            return state
        }
    }
}
