import XCTest
@testable import TsumugiCore

final class MixedTests: XCTestCase {
    var user: UserModel!
    var lexicon: LatinLexicon!
    var segmenter: MixedSegmenter!
    var session: Session!
    var commits: [String] = []

    override func setUpWithError() throws {
        let dict = try XCTUnwrap(SessionTests.dictionary, SessionTests.missingDictionary)
        user = UserModel(fileURL: nil)
        let converter = Converter(dictionary: dict, userModel: user)
        lexicon = LatinLexicon(fileURL: nil)
        for w in ["Tab", "Notion", "hook", "main"] { lexicon.learn(w, weight: 2) }
        segmenter = MixedSegmenter(converter: converter, lexicon: lexicon)
        segmenter.usesPresets = false
        session = Session(converter: converter, userModel: user)
        session.mixed = segmenter
        commits = []
        session.onCommit = { [unowned self] in self.commits.append($0) }
    }

    private func type(_ s: String) { for c in s { session.handle(.char(c)) } }
    private func pieces(_ raw: String) -> [String]? {
        segmenter.plan(raw: raw, final: true)?.pieces.map { $0.isEnglish ? "[" + $0.text + "]" : $0.text }
    }

    func testSingleLetterAfterNumberKeepsFollowingKanaSeparate() {
        session.autoSpacing = true
        type("2Qnanitukuruka")
        XCTAssertEqual(session.view.markedText, "2Q 何作るか")
        session.handle(.enter)
        XCTAssertNil(lexicon.lookup("qna"))
        lexicon.learn("Qna", weight: 2)
        XCTAssertEqual(pieces("2Qnanitukuruka"), ["2", "[Q]", "なにつくるか"])
        type("4qnanigadekiruka")
        XCTAssertEqual(session.view.markedText, " 4q 何ができるか")
        session.handle(.enter)
        XCTAssertEqual(commits, ["2Q 何作るか", " 4q 何ができるか"])
        XCTAssertEqual(pieces("5gdesu"), ["5", "[g]", "です"])
        for raw in ["3ken", "3nin", "3qa", "3kagetu", "3ttume"] {
            XCTAssertNil(pieces(raw), raw)
        }
    }

    func testTrailingLaughKeepsJapaneseAndCanResumeRomaji() {
        session.autoSpacing = true
        type("sorew")
        XCTAssertEqual(session.view.markedText, "それw")
        session.handle(.space)
        session.handle(.left)
        XCTAssertEqual(session.view.markedText, "それｗ")
        XCTAssertEqual(session.ownKeyRanges()?.last, 4..<5)
        XCTAssertTrue(session.view.candidates.contains("␣w"))
        session.handle(.escape)
        type("o")
        session.handle(.enter)
        XCTAssertEqual(commits, ["それを"])
    }

    func testTrailingLaughAfterMixedText() {
        session.autoSpacing = true
        type("Tabdesuw")
        session.commitAll()
        XCTAssertEqual(commits, ["Tab ですｗ"])
    }

    func testLearnedWordEndingInWStaysLatin() {
        lexicon.learn("New", weight: 2)
        type("new")
        session.handle(.enter)
        XCTAssertEqual(commits, ["New"])
    }

    func testSingleWTransliterationDoesNotDuplicateInput() {
        session.mixed = nil
        type("w")
        session.handle(.hiragana)
        session.handle(.enter)
        type("w")
        session.handle(.latin)
        session.handle(.enter)
        type("w")
        session.handle(.enter)
        XCTAssertEqual(commits, ["w", "w", "ｗ"])
    }

    func testTerminalFormSharesRawKeysWithThePreview() throws {
        for raw in ["w", "sorew", "Tabdesuw"] {
            let final = try XCTUnwrap(segmenter.plan(raw: raw, final: true))
            XCTAssertEqual(final.pieces.last?.role, .literal)
            XCTAssertEqual(final.pieces.last?.text, "ｗ")
            XCTAssertEqual(final.pieces.map(\.raw).joined(), raw)
            XCTAssertEqual(final.pending, "")
            XCTAssertEqual(final.hasEnglish, raw == "Tabdesuw")
            if let preview = segmenter.plan(raw: raw) {
                XCTAssertEqual(preview.pieces.map(\.raw).joined() + preview.pending, raw)
                XCTAssertEqual(preview.pending, "w")
            }
        }
        XCTAssertEqual(segmenter.plan(raw: "w", pins: [0..<1], final: true)?.pieces.last?.role, .latin)
        XCTAssertNotEqual(segmenter.plan(raw: "soreww", final: true)?.pieces.last?.role, .literal)
    }

    func testNumberedNamesRespectKanaBoundariesAndPins() {
        XCTAssertEqual(pieces("konoiPad9desu"), ["この", "[iPad]", "9です"])
        XCTAssertEqual(pieces("konoAPI2desu"), ["この", "[API]", "2です"])
        XCTAssertEqual(pieces("iOS18desu"), ["[iOS]", "18です"])
        let pinned = segmenter.plan(raw: "iPad9desu", pins: [1..<4], final: true)
        XCTAssertEqual(pinned?.pieces.map(\.text), ["い", "Pad", "9です"])
    }

    func testPlan() {
        XCTAssertEqual(pieces("tabdenaosu"), ["[Tab]", "でなおす"])
        XCTAssertEqual(pieces("korehanotiondesu"), ["これは", "[Notion]", "です"])
        XCTAssertEqual(pieces("hookwotomete"), ["[hook]", "をとめて"])
        XCTAssertNil(pieces("kyouhaiitenkidesune"))
        XCTAssertNil(pieces("soremadenikaku"))
        XCTAssertEqual(pieces("NYryokou"), ["[NY]", "りょこう"])
        XCTAssertNil(pieces("uvxdeonegai"))
        XCTAssertEqual(pieces("ko-dowomainniireru"), ["こーどを", "[main]", "にいれる"])
    }

    func testLowercaseNeedsAnExplicitSignalAndDoesNotReinforceItself() {
        let before = lexicon.count
        for _ in 0..<3 {
            for raw in ["dsk", "uvx", "uvxdeonegai", "dska"] {
                XCTAssertNil(pieces(raw))
                type(raw)
                session.handle(.enter)
            }
        }
        XCTAssertEqual(lexicon.count, before)
        type("uvx")
        session.handle(.latin)
        session.handle(.enter)
        XCTAssertEqual(pieces("uvxdeonegai"), ["[uvx]", "でおねがい"])
        type("uvxdeonegai")
        session.handle(.enter)
        XCTAssertEqual(lexicon.lookup("uvx")?.count, 2)
    }

    func testPendingWhileTyping() {
        let p = segmenter.plan(raw: "tabd")
        XCTAssertEqual(p?.pieces.map(\.text), ["Tab"])
        XCTAssertEqual(p?.pending, "d")
    }

    func testLexiconNeedsTwoSightings() {
        lexicon.learn("redis")
        XCTAssertNil(lexicon.lookup("redis"))
        lexicon.learn("redis")
        XCTAssertEqual(lexicon.lookup("redis")?.form, "redis")
        lexicon.reject("redis")
        XCTAssertNil(lexicon.lookup("redis"))
    }

    func testJapaneseBeatsPresetsUntilExplicitlyTaught() {
        segmenter.usesPresets = true
        let converter = Converter(dictionary: SessionTests.dictionary!, userModel: user)
        let fresh = MixedSegmenter(converter: converter, lexicon: LatinLexicon(fileURL: nil))
        for raw in ["attimein", "time", "mine", "memowotoru", "mainnomode"] {
            XCTAssertNil(fresh.plan(raw: raw, final: true), raw)
        }
        lexicon.learn("node", weight: 2)
        XCTAssertNil(pieces("korehasounanodearu"))
        XCTAssertNil(pieces("memowotoru"))
        type("memo")
        session.handle(.latin)
        session.handle(.enter)
        XCTAssertEqual(pieces("memowotoru")?.first, "[memo]")
    }

    func testPresetDoesNotLearnOrStealPendingKana() {
        segmenter.usesPresets = true
        let before = lexicon.count
        for word in ["docker", "const", "async", "github"] {
            XCTAssertEqual(pieces(word + "desu"), ["[" + word + "]", "です"])
            type(word + "desu")
            session.handle(.enter)
        }
        XCTAssertEqual(lexicon.count, before)
        type("let")
        XCTAssertFalse(session.view.markedText.contains("let"))
        session.handle(.backspace)
        type("ki")
        XCTAssertNil(segmenter.plan(raw: "leki"))
        lexicon.reject("docker")
        XCTAssertNil(pieces("dockerdesu"))
    }

    func testAdjacentLatinSpansMergeIntoOneWord() {
        XCTAssertEqual(segmenter.plan(raw: "tabnotion", pins: [0..<3, 3..<9], final: true)?.pieces.map(\.text), ["tabnotion"])
    }

    func testSymbolsInsideMixedInputFollowRomajiRules() {
        XCTAssertEqual(pieces("tabde,naosu"), ["[Tab]", "で、なおす"])
    }

    func testLongVowelMarkStaysInKana() {
        XCTAssertEqual(pieces("tabdeko-do"), ["[Tab]", "でこーど"])
    }

    func testLatinResizeUsesRawKeysAndRestoresKana() {
        type("tabdenaosu")
        session.handle(.space)
        let before = session.view.segments
        session.handle(.shiftRight)
        XCTAssertEqual(session.view.segments.first, "tabd")
        XCTAssertEqual(session.pinnedRanges, [0..<4])
        session.handle(.shiftLeft)
        XCTAssertEqual(session.view.segments, before)
        XCTAssertEqual(session.pinnedRanges, [0..<3])
        session.handle(.escape)
        XCTAssertTrue(session.pinnedRanges.isEmpty)
        XCTAssertEqual(session.view.markedText, "Tabで直す")
    }

    func testResizeAcrossDoubleNReparsesTheSuffix() {
        session.autoSpacing = true
        type("Mint")
        session.handle(.latin)
        type("annoyoyaku")
        session.handle(.space)
        XCTAssertEqual(session.view.segments.first, "Mint")
        session.handle(.shiftRight)
        XCTAssertEqual(session.view.segments.first, "Minta")
        session.handle(.shiftRight)
        XCTAssertEqual(session.ownKeyRanges()?.first, 0..<6)
        session.handle(.enter)
        XCTAssertEqual(commits, ["Mintan の予約"])
        XCTAssertEqual(lexicon.lookup("mintan")?.form, "Mintan")
    }

    func testCapitalizedNameCanExtendKnownPrefix() {
        lexicon.learn("Mint", weight: 2)
        XCTAssertEqual(pieces("Mintan"), ["[Mintan]"])
        XCTAssertEqual(pieces("Mintandesu"), ["[Mintan]", "です"])
        XCTAssertEqual(pieces("Mintdeasobu"), ["[Mint]", "であそぶ"])
    }

    func testTypingCommitsMixedText() {
        type("tabdenaosu")
        XCTAssertEqual(session.view.markedText, "Tabで直す")
        session.handle(.enter)
        XCTAssertEqual(commits, ["Tabで直す"])
        XCTAssertEqual(user.stats.phrases, 0)
    }

    func testJapaneseOnlyIsUnchanged() {
        type("kyouhaiitenkidesune")
        XCTAssertEqual(session.view.markedText, "今日はいい天気ですね")
        session.handle(.enter)
        XCTAssertEqual(commits, ["今日はいい天気ですね"])
    }

    func testCapitalWordIsLearned() {
        type("Redisdesu")
        XCTAssertEqual(session.view.segments.first, "Redis")
        session.handle(.enter)
        type("redisdesu")
        XCTAssertEqual(session.view.segments.first, "Redis")
    }

    func testLatinKeyPinsTailWord() {
        type("watasihamineo")
        XCTAssertFalse(session.view.markedText.contains("mineo"))
        session.handle(.latin)
        XCTAssertTrue(session.view.markedText.hasSuffix("mineo"))
        type("desu")
        session.handle(.enter)
        XCTAssertEqual(commits.last, "私はmineoです")
        type("mineodesu")
        XCTAssertEqual(session.view.segments.first, "mineo")
    }

    func testChoosingKanaRejectsWord() {
        type("maindesu")
        XCTAssertEqual(session.view.segments.first, "main")
        session.handle(.space)
        let i = try! XCTUnwrap(session.view.candidates.firstIndex(of: "まいん"))
        for _ in 0..<i { session.handle(.space) }
        session.handle(.enter)
        XCTAssertEqual(commits.last?.hasPrefix("まいん"), true)
        type("maindesu")
        XCTAssertNotEqual(session.view.segments.first, "main")
    }

    func testBackspaceKeepsMixedPrefixAndChosenSegments() throws {
        type("kisya")
        session.handle(.space)
        session.handle(.space)
        let chosen = try XCTUnwrap(session.view.segments.first)
        type("tabkonn")
        session.handle(.backspace)
        XCTAssertEqual(session.view.markedText, chosen + "Tabこ")
        session.commitAll()
        XCTAssertEqual(commits, [chosen + "Tabこ"])
    }

    func testEditingNeverCommitsEarlyOrTwice() {
        var rng = SystemRandomNumberGenerator.Seeded(seed: 13)
        let edits: [Key] = [.backspace, .escape, .space, .left, .right, .down, .up,
                            .shiftLeft, .shiftRight, .latin, .hiragana, .katakana, .char("a"), .char("n")]
        for raw in ["konn", "kya", "Tabdesu", "mainnomode", "3/8", "sorew", "iPad9"] {
            for _ in 0..<12 {
                commits = []
                type(raw)
                var trace = raw
                for _ in 0..<12 {
                    let key = edits.randomElement(using: &rng)!
                    trace += " " + String(describing: key)
                    session.handle(key)
                    let v = session.view
                    if let focus = v.focus {
                        XCTAssertTrue(v.segments.indices.contains(focus), trace)
                        XCTAssertTrue(v.candidates.indices.contains(v.candidateIndex), trace)
                    }
                    XCTAssertTrue(commits.isEmpty, trace)
                }
                let active = session.isComposing
                session.commitAll()
                let first = commits
                XCTAssertEqual(first.count, active ? 1 : 0, trace)
                session.commitAll()
                XCTAssertEqual(commits, first, trace)
                XCTAssertFalse(session.isComposing, trace)
            }
        }
    }

    func testBackspaceUndoesEnglish() {
        type("tabd")
        for _ in 0..<2 { session.handle(.backspace) }
        XCTAssertEqual(session.view.markedText, "た")
    }

    func testSpacing() {
        XCTAssertTrue(Spacing.needsSpace(after: "context", before: "manager", betweenWords: true))
        XCTAssertFalse(Spacing.needsSpace(after: "context", before: "manager"))
    }

    func testShortIdentifierBoundary() {
        XCTAssertEqual(pieces("_gamewo"), ["[_game]", "を"])
        XCTAssertEqual(pieces("_xno"), ["[_x]", "の"])
    }

    func testIdentifierIsKeptAsTyped() {
        XCTAssertEqual(pieces("is_editable"), ["[is_editable]"])
        XCTAssertEqual(pieces("konois_editablewo"), ["この", "[is_editable]", "を"])
        XCTAssertEqual(pieces("max_retry_countgaookii"), ["[max_retry_count]", "がおおきい"])
        XCTAssertEqual(pieces("sonotoki__init__ga"), ["そのとき", "[__init__]", "が"])
        XCTAssertEqual(pieces("tab_index"), ["[tab_index]"])
        XCTAssertNil(segmenter.plan(raw: "is_")?.pieces.first { $0.text == "is_" })
        XCTAssertEqual(segmenter.plan(raw: "is_ed")?.pieces.map(\.text), ["is_ed"])
    }

    func testTypingIdentifierCommitsHalfWidth() {
        type("is_editable")
        XCTAssertEqual(session.view.markedText, "is_editable")
        session.handle(.enter)
        XCTAssertEqual(commits, ["is_editable"])
    }

    func testErasingAutoLatinRightAfterCommitRejectsIt() {
        var clock = 1_000_000.0
        user.now = { clock }
        lexicon.learn("redis"); lexicon.learn("redis")
        type("redisdesu")
        XCTAssertEqual(session.view.segments.first, "redis")
        session.handle(.enter)
        session.handle(.backspace); session.handle(.backspace)
        XCTAssertNotNil(lexicon.lookup("redis"))
        clock += 1
        session.handle(.backspace)
        XCTAssertNil(lexicon.lookup("redis"))
    }

    func testErasingLaterDoesNotReject() {
        var clock = 1_000_000.0
        user.now = { clock }
        lexicon.learn("redis"); lexicon.learn("redis")
        type("redis")
        session.handle(.enter)
        clock += Session.latinEraseWindow + 1
        session.handle(.backspace)
        XCTAssertNotNil(lexicon.lookup("redis"))
    }

    func testExplicitLatinIsNotRejectedByErasing() {
        type("Redisdesu")
        session.handle(.enter)
        for _ in 0..<7 { session.handle(.backspace) }
        XCTAssertNotNil(lexicon.lookup("redis"))
    }

    func testWholeRawCandidateUndoesMixedSplit() throws {
        type("konomainwo")
        session.handle(.space)
        let list = session.view.candidates
        XCTAssertEqual(list.last, "konomainwo")
        for _ in 0..<(list.count - 1) { session.handle(.space) }
        XCTAssertEqual(session.view.markedText, "konomainwo")
        session.handle(.enter)
        XCTAssertEqual(commits, ["konomainwo"])
    }
}
