import XCTest
@testable import TsumugiCore

final class SessionTests: XCTestCase {
    static let missingDictionary = "build/system.dict がありません。make dict で作れます"
    static let dictionary: SystemDictionary? = {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("build/system.dict")
        return try? SystemDictionary(url: url)
    }()

    var user: UserModel!
    var session: Session!
    var commits: [String] = []
    var clock = 1_000_000.0

    override func setUpWithError() throws {
        let dict = try XCTUnwrap(Self.dictionary, Self.missingDictionary)
        user = UserModel(fileURL: nil)
        user.now = { [unowned self] in self.clock }
        session = Session(converter: Converter(dictionary: dict, userModel: user), userModel: user)
        commits = []
        session.onCommit = { [unowned self] in self.commits.append($0) }
    }

    private func type(_ s: String) { for c in s { session.handle(.char(c)) } }

    private func useNeural(_ llm: FakeNeural) {
        session = Session(converter: Converter(dictionary: Self.dictionary!, userModel: user), userModel: user, neural: llm)
        session.runsNeuralInline = true
        session.onCommit = { [unowned self] in self.commits.append($0) }
    }

    private func commitSecondCandidate(_ keys: String) -> (original: String, picked: String) {
        type(keys)
        let original = session.view.markedText
        session.handle(.space)
        session.handle(.space)
        let picked = session.view.candidates[session.view.candidateIndex]
        session.handle(.enter)
        return (original, picked)
    }

    private func pick(_ surface: String) throws {
        session.handle(.space)
        let i = try XCTUnwrap(session.view.candidates.firstIndex(of: surface))
        for _ in 0..<i { session.handle(.space) }
        session.handle(.enter)
    }

    func testConverter() throws {
        let c = Converter(dictionary: try XCTUnwrap(Self.dictionary))
        XCTAssertEqual(c.convert("きょうはいいてんきですね").first?.text, "今日はいい天気ですね")
        XCTAssertEqual(c.convert("おせわになっております").first?.text, "お世話になっております")
        XCTAssertEqual(c.convert("2026ねん3がつ").first?.text, "2026年3月")
        let n = c.convert("こうせいをかくにんする", nbest: 8)
        XCTAssertEqual(n.count, 8)
        XCTAssertEqual(Set(n.map(\.text)).count, 8)
        XCTAssertTrue(zip(n, n.dropFirst()).allSatisfy { $0.cost <= $1.cost })
        for conv in n { XCTAssertEqual(conv.reading, "こうせいをかくにんする") }
        XCTAssertEqual(c.cheapestConversion(of: "かれのこうえんをきいた", producing: "彼の講演を聞いた")?.text, "彼の講演を聞いた")
        XCTAssertNil(c.cheapestConversion(of: "かれのこうえんをきいた", producing: "彼の講演を見た"))
        XCTAssertEqual(c.cheapestConversion(of: "ちゃっとじーぴーてぃーをつかう", producing: "ChatGPTを使う")?.text, "ChatGPTを使う")
        XCTAssertFalse(c.convert("ぬぬぬぬっっっゃゃ").isEmpty)
    }

    func testLiveConversionAndCommit() {
        type("kyouhaiitenkidesune")
        XCTAssertEqual(session.view.markedText, "今日はいい天気ですね")
        XCTAssertTrue(session.handle(.enter))
        XCTAssertEqual(commits, ["今日はいい天気ですね"])
        XCTAssertFalse(session.view.isComposing)
        XCTAssertFalse(session.handle(.enter))
        XCTAssertFalse(session.handle(.tab))
    }

    func testTransliterateKeepsHeldVisible() {
        type("kyou")
        session.handle(.space)
        type("ha")
        session.handle(.katakana)
        XCTAssertEqual(session.view.segments, ["今日", "ハ"])
        XCTAssertEqual(session.view.focus, 1)
        session.handle(.escape)
        XCTAssertEqual(session.view.markedText, "今日は")
        session.handle(.katakana)
        session.handle(.enter)
        XCTAssertEqual(commits, ["今日ハ"])
    }

    func testSpacingIsPartOfConversion() {
        session.autoSpacing = true
        type("3kennkakuninnsimasita")
        XCTAssertEqual(session.view.markedText, "3 件確認しました")
        session.handle(.enter)
        XCTAssertEqual(commits, ["3 件確認しました"])
        XCTAssertEqual(session.lastCommittedReading, "3けんかくにんしました")
    }

    func testUnspacedFormIsSecondCandidateAndIsNotLearned() {
        session.autoSpacing = true
        type("3kenn")
        session.handle(.space)
        XCTAssertEqual(Array(session.view.candidates.prefix(2)), ["3 件", "3件"])
        session.handle(.space)
        XCTAssertEqual(session.view.markedText, "3件")
        session.handle(.enter)
        XCTAssertEqual(commits, ["3件"])
        XCTAssertTrue(user.learnedWords(reading: "3けん").isEmpty)
    }

    func testLeadingSpaceFollowsTextBeforeCursor() {
        session.autoSpacing = true
        session.tailProvider = { "OK" }
        type("desu")
        XCTAssertEqual(session.view.markedText, " です")
        session.tailProvider = { "OK " }
        XCTAssertEqual(session.view.markedText, "です")
        session.tailProvider = { "OK" }
        session.autoSpacing = false
        XCTAssertEqual(session.view.markedText, "です")
    }

    func testDigitsAndSymbolsCompose() {
        type("2026")
        XCTAssertTrue(session.view.isComposing)
        session.handle(.enter)
        XCTAssertEqual(commits.last, "2026")
        type("2026")
        session.handle(.space)
        session.handle(.space)
        session.handle(.enter)
        XCTAssertEqual(commits.last, "２０２６")
        type("(")
        session.handle(.space)
        session.handle(.space)
        session.handle(.enter)
        XCTAssertEqual(commits.last, "(")
    }

    func testBackspaceShowsReadingUntilNextKey() {
        type("konn")
        session.handle(.backspace)
        XCTAssertEqual(session.view.markedText, "こ")
        XCTAssertNil(session.view.ghost)
        type("i")
        XCTAssertEqual(session.view.markedText, "恋")
        session.handle(.backspace)
        session.handle(.enter)
        XCTAssertEqual(commits, ["こ"])
    }

    func testPendingRomajiAndBackspace() {
        type("kak")
        XCTAssertEqual(session.view.segments.last, "k")
        session.handle(.backspace)
        session.handle(.backspace)
        XCTAssertFalse(session.view.isComposing)
        type("kan")
        session.handle(.enter)
        XCTAssertEqual(session.lastCommittedReading, "かん")
        XCTAssertEqual(commits.last?.count, 1)
    }

    func testCandidateSelectionLearns() {
        type("kouseiwokakuninsuru")
        let first = session.view.markedText
        session.handle(.space)
        XCTAssertEqual(session.view.focus, 0)
        XCTAssertEqual(session.view.candidateIndex, 0)
        XCTAssertEqual(session.view.markedText, first)
        session.handle(.space)
        let v = session.view
        XCTAssertEqual(v.candidateIndex, 1)
        let picked = v.candidates[1]
        XCTAssertNotEqual(picked, v.candidates[0])
        session.handle(.enter)
        XCTAssertNotEqual(commits.last, first)
        XCTAssertTrue(commits.last!.hasPrefix(picked))
        type("kouseiwokakuninsuru")
        XCTAssertTrue(session.view.markedText.hasPrefix(picked))
    }

    func testSingleSpaceThenEnterKeepsLiveConversion() {
        type("kono")
        let live = session.view.markedText
        session.handle(.space)
        session.handle(.enter)
        XCTAssertEqual(commits, [live])
        XCTAssertEqual(user.stats.words, 0)
    }

    func testQuickRedoUnlearnsHastyChoice() throws {
        let (original, hasty) = commitSecondCandidate("kisya")
        XCTAssertNotEqual(hasty, original)
        XCTAssertEqual(commits.last, hasty)
        clock += 10
        type("kisya")
        XCTAssertEqual(session.view.markedText, hasty)
        try pick(original)
        XCTAssertEqual(commits.last, original)
        XCTAssertFalse(user.learnedWords(reading: "きしゃ").contains { $0.word.surface == hasty })
    }

    func testLateRedoKeepsEarlierChoice() throws {
        let (original, earlier) = commitSecondCandidate("kisya")
        XCTAssertNotEqual(earlier, original)
        clock += Session.redoWindow + 1
        type("kisya")
        XCTAssertEqual(session.view.markedText, earlier)
        try pick(original)
        XCTAssertEqual(commits.last, original)
        XCTAssertTrue(user.learnedWords(reading: "きしゃ").contains { $0.word.surface == earlier })
    }

    func testSegmentResizeAndEscape() {
        type("kyouhaisyaniiku")
        session.handle(.right)
        let before = session.view.segments
        session.handle(.shiftLeft)
        XCTAssertNotEqual(session.view.segments, before)
        XCTAssertEqual(session.view.segments.joined().isEmpty, false)
        session.handle(.escape)
        XCTAssertNil(session.view.focus)
        XCTAssertEqual(session.view.segments, before)
        session.handle(.katakana)
        session.handle(.enter)
        XCTAssertEqual(commits, ["キョウハイシャニイク"])
        type("apple")
        session.handle(.latin)
        session.handle(.enter)
        XCTAssertEqual(commits.last, "apple")
    }

    func testSegmentResizeIsLearned() {
        type("kokodehakimonowonugu")
        XCTAssertNotEqual(session.view.markedText, "ここで履物を脱ぐ")
        session.handle(.right)
        session.handle(.shiftLeft)
        XCTAssertEqual(session.view.segments.first, "ここで")
        session.handle(.right)
        for _ in 0..<3 { session.handle(.shiftRight) }
        session.handle(.enter)
        let resized = try! XCTUnwrap(commits.last)
        XCTAssertEqual(resized, "ここで履物を脱ぐ")
        clock += Session.redoWindow + 1
        type("kokodehakimonowonugu")
        session.handle(.enter)
        XCTAssertEqual(commits.last, resized)
    }

    func testFullWidthParentheses() {
        type("(")
        type("kakko")
        type(")")
        session.handle(.enter)
        XCTAssertTrue(commits.first?.hasPrefix("（") == true && commits.first?.hasSuffix("）") == true, "\(commits)")
    }

    func testTypingAfterSelectionDoesNotCommit() {
        type("kisya")
        session.handle(.space)
        session.handle(.space)
        let chosen = try! XCTUnwrap(session.view.segments.first)
        type("kokodesu")
        XCTAssertTrue(commits.isEmpty)
        XCTAssertTrue(session.view.markedText.hasPrefix(chosen))
        session.handle(.enter)
        XCTAssertEqual(commits.count, 1)
        XCTAssertTrue(commits[0].hasPrefix(chosen))
    }

    func testHeldSelectionEditing() {
        type("kisya")
        session.handle(.space)
        session.handle(.space)
        let chosen = try! XCTUnwrap(session.view.segments.first)
        type("ko")
        session.handle(.escape)
        XCTAssertEqual(session.view.markedText, chosen)
        session.handle(.backspace)
        XCTAssertEqual(session.view.markedText, String(chosen.dropLast()))
        session.handle(.escape)
        XCTAssertFalse(session.view.isComposing)
        XCTAssertTrue(commits.isEmpty)
    }

    func testNumberKeyOnLastSegmentDoesNotCommit() {
        type("kisya")
        session.handle(.space)
        session.handle(.char("2"))
        XCTAssertTrue(commits.isEmpty)
        XCTAssertTrue(session.view.isComposing)
    }

    func testRepeatedPhrasesDoNotProduceGhosts() {
        for _ in 0..<4 {
            type("osewaninatteorimasu")
            session.handle(.enter)
            XCTAssertNil(session.view.ghost)
            type("tanakadesu")
            session.handle(.enter)
        }
        type("osewa")
        XCTAssertNil(session.view.ghost)
        XCTAssertEqual(user.stats.phrases, 0)
    }

    func testNeuralCompletionWithTabAndEscape() {
        let llm = FakeNeural()
        llm.prediction = "おせわになっております"
        session = Session(converter: Converter(dictionary: Self.dictionary!, userModel: user), userModel: user, neural: llm)
        session.runsNeuralInline = true
        session.onCommit = { [unowned self] in self.commits.append($0) }
        type("osewa")
        XCTAssertNotNil(session.view.ghost)
        session.handle(.tab)
        XCTAssertEqual(commits, ["お世話になっております"])
        type("osewa")
        XCTAssertNotNil(session.view.ghost)
        session.handle(.escape)
        XCTAssertNil(session.view.ghost)
        XCTAssertTrue(session.view.isComposing)
        type("ni")
        XCTAssertNil(session.view.ghost)
        session.handle(.escape)
        XCTAssertFalse(session.isComposing)
    }

    func testShortLearnedWordDoesNotSplitLongerWords() throws {
        let dict = try XCTUnwrap(SessionTests.dictionary, Self.missingDictionary)
        let user = UserModel(fileURL: nil)
        user.learnChoice(reading: "え", surface: "絵", lid: 1851, rid: 1851, cost: 3658, firstCandidateCost: 3488)
        let converter = Converter(dictionary: dict, userModel: user)
        XCTAssertEqual(converter.convert("えいじ").first?.segments.map(\.surface), ["英字"])
        XCTAssertEqual(converter.convert("え").first?.segments.map(\.surface), ["絵"])
    }

    func testChoosingCandidateTeachesNextSession() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        let dict = try XCTUnwrap(Self.dictionary)
        func reopen() {
            user = UserModel(fileURL: url)
            let sessionConverter = Converter(dictionary: dict, userModel: user)
            session = Session(converter: sessionConverter, userModel: user)
            session.mixed = MixedSegmenter(converter: sessionConverter, lexicon: LatinLexicon(fileURL: nil))
        }
        reopen()
        type("kikou")
        session.handle(.space)
        let index = try XCTUnwrap(session.view.candidates.firstIndex(of: "帰港"))
        for _ in 0..<index { session.handle(.down) }
        XCTAssertEqual(session.view.markedText, "帰港")
        session.handle(.enter)
        user.saveNow()
        reopen()
        type("kikou")
        XCTAssertEqual(session.view.markedText, "帰港")
    }

    func testLegacyPhrasesArePreservedButNotSuggested() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        let old = #"{"version":1,"words":{},"phrases":{"あした":{"reading":"あしたは","surface":"明日は","count":10,"last":1000000}},"nexts":{}}"#
        try Data(old.utf8).write(to: url)
        user = UserModel(fileURL: url)
        session = Session(converter: Converter(dictionary: Self.dictionary!, userModel: user), userModel: user)
        type("asita")
        XCTAssertNil(session.view.ghost)
        session.handle(.enter)
        user.saveNow()
        XCTAssertEqual(UserModel(fileURL: url).stats.phrases, 1)
    }

    func testUserModelPersistence() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("tsumugi-test-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: url) }
        let a = UserModel(fileURL: url)
        a.recordReading("よろしくおねがいします", continuesPreviousCommit: false)
        a.learnChoice(reading: "こうせい", surface: "校正", lid: 1851, rid: 1851, cost: 5000, firstCandidateCost: 3000)
        a.saveNow()
        let b = UserModel(fileURL: url)
        XCTAssertNotNil(b.habit(after: "よろしくおねがいし"))
        XCTAssertEqual(b.learnedWords(reading: "こうせい").first?.word.surface, "校正")
        XCTAssertLessThan(b.learnedWords(reading: "こうせい")[0].effectiveCost, 3000)
        b.forgetAll()
        XCTAssertNil(UserModel(fileURL: url).habit(after: "よろしくおねがいし"))
    }

    func testAppContextIsNeverSaved() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("tsumugi-test-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: url) }
        let saved = UserModel(fileURL: url)
        session = Session(converter: Converter(dictionary: Self.dictionary!, userModel: saved), userModel: saved, neural: FakeNeural())
        session.runsNeuralInline = true
        session.contextProvider = { "社外秘の本文XYZ" }
        type("kyouhaiitenki")
        session.handle(.enter)
        saved.saveNow()
        let text = try String(contentsOf: url, encoding: .utf8)
        XCTAssertFalse(text.contains("社外秘"))
        XCTAssertFalse(text.contains("XYZ"))
    }

    func testLeadingSpaceIsMarkedInCandidateList() {
        session.autoSpacing = true
        session.tailProvider = { "Tab" }
        type("dehiraku")
        session.handle(.space)
        XCTAssertEqual(session.view.candidates.first?.first, "␣")
        XCTAssertEqual(session.view.markedText.first, " ")
    }

    func testLateConversionCannotOverwriteNewInput() {
        let started = expectation(description: "最初の変換を開始")
        let updated = expectation(description: "最新の変換だけを反映")
        let gate = DispatchSemaphore(value: 0)
        let llm = FakeNeural()
        llm.conversion = { reading in
            if reading == "こうえん" {
                started.fulfill()
                guard gate.wait(timeout: .now() + 5) == .success else { return nil }
                return "講演"
            }
            return reading == "こうえんを" ? "講演を" : nil
        }
        session = Session(converter: Converter(dictionary: Self.dictionary!, userModel: user), userModel: user, neural: llm)
        session.neuralDeadline = 0
        session.predictionEnabled = false
        var stats = Counts()
        session.observation = InputObservation(app: "test", valid: { true }) { _, c in stats.merge(c, uniquingKeysWith: +) }
        session.onAsyncUpdate = { [weak session] in
            XCTAssertEqual(session?.view.markedText, "講演を")
            updated.fulfill()
        }
        type("kouenn")
        wait(for: [started], timeout: 3)
        type("wo")
        gate.signal()
        wait(for: [updated], timeout: 3)
        XCTAssertGreaterThan(stats["zenz.discarded"] ?? 0, 0)
        XCTAssertEqual(stats["zenz.late"], 1)
        XCTAssertGreaterThanOrEqual(stats["zenz.timeout"] ?? 0, 1)
        XCTAssertLessThanOrEqual(stats["zenz.timeout"] ?? 0, stats["zenz.requests"] ?? 0)
    }

    func testObservationSeparatesBrowsingFromChanging() {
        var stats = Counts()
        session.observation = InputObservation(app: "test", valid: { true }) { _, c in stats.merge(c, uniquingKeysWith: +) }
        type("kouenn")
        session.handle(.space)
        session.handle(.escape)
        session.handle(.enter)
        session.handle(.backspace)
        type("kouenn")
        session.handle(.space)
        session.handle(.down)
        session.handle(.enter)
        XCTAssertEqual(stats["commit"], 2)
        XCTAssertEqual(stats["returned"], 1)
        XCTAssertEqual(stats["other"], 1)
        XCTAssertEqual(stats["deleteAfter"], 1)
    }

    func testLateConversionUpdatesComposition() {
        let gate = DispatchSemaphore(value: 0)
        let llm = FakeNeural()
        llm.conversion = { reading in
            guard reading == "こうえん" else { return nil }
            guard gate.wait(timeout: .now() + 2) == .success else { return nil }
            return "講演"
        }
        session = Session(converter: Converter(dictionary: Self.dictionary!, userModel: user), userModel: user, neural: llm)
        session.neuralDeadline = 0
        session.predictionEnabled = false
        let updated = expectation(description: "変換の反映")
        session.onAsyncUpdate = { updated.fulfill() }
        type("kouenn")
        gate.signal()
        wait(for: [updated], timeout: 3)
        XCTAssertEqual(session.view.markedText, "講演")
    }

    func testAppContextIsUsedAsLeftContext() {
        let llm = FakeNeural()
        useNeural(llm)
        let document = "田中様\nお世話になっております。"
        session.contextProvider = { document }
        type("kyou")
        XCTAssertEqual(llm.contexts.last, document)
    }

    func testOwnCommitJoinsContextBeforeAppReflectsIt() {
        let llm = FakeNeural()
        useNeural(llm)
        let document = "田中様\nお世話になっております。"
        session.contextProvider = { document }
        type("kyou")
        session.handle(.enter)
        XCTAssertEqual(llm.contexts.last, document + commits[0])
    }

    func testUnreadableAppUsesOwnCommitsAsContext() {
        let llm = FakeNeural()
        useNeural(llm)
        let document = "田中様\nお世話になっております。"
        session.contextProvider = { document }
        type("kyou")
        session.handle(.enter)
        session.contextProvider = { nil }
        type("ha")
        XCTAssertEqual(llm.contexts.last, document + commits[0])
    }

    func testGhostDisappearsWhenRomajiDiverges() {
        let llm = FakeNeural()
        llm.prediction = "しりょうをてんぷ"
        session = Session(converter: Converter(dictionary: Self.dictionary!, userModel: user), userModel: user, neural: llm)
        session.runsNeuralInline = true
        type("siryou")
        XCTAssertEqual(session.view.ghost?.reading, "しりょうをてんぷ")
        let partOfWo = "w"
        type(partOfWo)
        XCTAssertNotNil(session.view.ghost)
        session.handle(.backspace)
        let neverWo = "n"
        type(neverWo)
        XCTAssertNil(session.view.ghost)
    }

    private func recordGreetingTwice() {
        for _ in 0..<2 {
            user.recordReading("おせわになっております。", continuesPreviousCommit: false)
            user.recordReading("つむぎかぶしきがいしゃのいしいです。", continuesPreviousCommit: true)
        }
    }

    func testHabitSpansCommitBoundaries() {
        XCTAssertNil(user.habit(after: "つむぎか"))
        recordGreetingTwice()
        let h = user.habit(after: "なっております。")
        XCTAssertEqual(h?.nextKanaShares, ["つ": 1])
        XCTAssertGreaterThan(h?.weightAgainstLLM ?? 0, 0.3)
        XCTAssertEqual(user.habit(after: "つむぎか")?.nextKanaShares, ["ぶ": 1])
    }

    func testHabitDoesNotLinkSeparateGroups() {
        recordGreetingTwice()
        XCTAssertNil(user.habit(after: "いしいです。")?.nextKanaShares["お"])
        XCTAssertNil(user.habit(after: "つむ"))
    }

    func testHabitWeighsRepeatedTypingMoreButStaysAFraction() throws {
        recordGreetingTwice()
        let twice = try XCTUnwrap(user.habit(after: "なっております。"))
        recordGreetingTwice()
        let fourTimes = try XCTUnwrap(user.habit(after: "なっております。"))
        XCTAssertGreaterThan(fourTimes.weightAgainstLLM, twice.weightAgainstLLM)
        for _ in 0..<8 { recordGreetingTwice() }
        let often = try XCTUnwrap(user.habit(after: "なっております。"))
        XCTAssertLessThan(often.weightAgainstLLM, 1)
        for habit in [twice, fourTimes, often] {
            XCTAssertLessThanOrEqual(habit.nextKanaShares.values.reduce(0, +), 1 + 1e-5)
            XCTAssertTrue(habit.nextKanaShares.values.allSatisfy { $0 > 0 })
        }
    }

    func testSessionPassesHabitToPrediction() {
        recordGreetingTwice()
        let llm = FakeNeural()
        useNeural(llm)
        type("osewaninatteorimasu.")
        session.handle(.enter)
        XCTAssertEqual(llm.habits.last??("")?.nextKanaShares, ["つ": 1])
        user.forgetAll()
        XCTAssertNil(user.habit(after: "なっております。"))
    }

    func testRomajiKeys() {
        XCTAssertEqual(Romaji.keys(for: "きょうはがっこうにいった。"), "kyouhagakkouniitta.")
        XCTAssertEqual(Romaji.keys(for: "しんぶんをよんだ"), "sinnbunnwoyonnda")
        XCTAssertTrue(Romaji.isTyping("sh", toward: "しょうひん"))
        XCTAssertTrue(Romaji.isTyping("k", toward: "っか"))
        XCTAssertTrue(Romaji.isTyping("n", toward: "んで"))
        XCTAssertFalse(Romaji.isTyping("k", toward: "さ"))
        XCTAssertTrue(Romaji.isTyping("", toward: ""))
    }

    func testSwitchingToLatinKeepsComposition() {
        type("kore")
        session.setDirectInput(true)
        XCTAssertTrue(session.isComposing)
        XCTAssertTrue(commits.isEmpty)
        type("iPhone")
        session.handle(.space)
        type("15,")
        XCTAssertEqual(session.view.markedText, "これiPhone 15,")
        session.setDirectInput(false)
        type("noke-su")
        XCTAssertTrue(session.view.markedText.hasPrefix("これiPhone 15,"))
        XCTAssertTrue(session.view.markedText.hasSuffix("ケース"), session.view.markedText)
        session.handle(.enter)
        XCTAssertEqual(commits.count, 1)
        XCTAssertTrue(commits[0].hasPrefix("これiPhone 15,"))
    }

    func testLatinModeFlushesPendingAndPassesThroughWhenIdle() {
        type("kan")
        session.setDirectInput(true)
        XCTAssertFalse(session.view.markedText.contains("n"), session.view.markedText)
        session.handle(.backspace)
        session.handle(.backspace)
        XCTAssertFalse(session.isComposing)
        XCTAssertFalse(session.handle(.char("a")))
        XCTAssertFalse(session.handle(.space))
        XCTAssertNil(session.view.ghost)
        session.setDirectInput(false)
        type("a")
        XCTAssertEqual(session.view.markedText, "あ")
    }

    func testDecimalsStayHalfWidth() {
        type("3.14")
        XCTAssertEqual(session.view.markedText, "3.14")
        session.handle(.enter)
        type("1,000.5")
        session.handle(.enter)
        type("300desu.")
        session.handle(.enter)
        XCTAssertEqual(commits, ["3.14", "1,000.5", "300です。"])
    }

    func testHalfWidthSymbolCandidate() {
        XCTAssertEqual(Width.halvedNearAlnum("3。14 です"), "3.14 です")
        XCTAssertEqual(Width.halvedNearAlnum("v1。2"), "v1.2")
        XCTAssertNil(Width.halvedNearAlnum("です。"))
        type("kyouha3")
        session.handle(.char("."))
        session.handle(.enter)
        XCTAssertEqual(commits.last, "今日は3。")
    }

    func testWholeRawCandidateForSymbols() {
        type("a_b")
        session.handle(.space)
        XCTAssertEqual(session.view.candidates.last, "a_b")
        session.handle(.escape)
        session.handle(.escape)
        session.handle(.escape)
        type("kyouha")
        session.handle(.space)
        XCTAssertFalse(session.view.candidates.contains("kyouha"))
    }
}

private final class FakeNeural: NeuralAssist {
    var contexts: [String] = []
    var habits: [HabitHint?] = []
    var prediction: String?
    var conversion: ((String) -> String?)?

    func convert(reading: String, leftContext: String, isCancelled: () -> Bool) -> String? {
        contexts.append(leftContext)
        return conversion?(reading)
    }

    func predict(readingPrefix: String, leftContext: String, habit: HabitHint?, isCancelled: () -> Bool) -> NeuralPrediction? {
        contexts.append(leftContext)
        habits.append(habit)
        guard let p = prediction, p.hasPrefix(readingPrefix), p.count > readingPrefix.count else { return nil }
        return NeuralPrediction(readingPrefix: readingPrefix, continuation: String(p.dropFirst(readingPrefix.count)), confidence: 0.9)
    }
}
