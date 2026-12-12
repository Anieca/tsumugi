import Foundation

/// 入力メソッドが受け取るキー。
public enum Key: Equatable {
    case char(Character)
    case space, shiftSpace, enter, backspace, escape, tab
    case left, right, up, down, shiftLeft, shiftRight
    case hiragana, katakana, latin
}

/// Tab で確定できる先読み。
public struct Ghost: Equatable {
    public enum Source: Equatable { case history, neural }
    /// Tab を押したときに確定される文字列。
    public var text: String
    public var reading: String
    public var source: Source

    public init(text: String, reading: String, source: Source) {
        self.text = text
        self.reading = reading
        self.source = source
    }
}

/// 画面に出すべき内容。
public struct SessionView: Equatable {
    /// 未確定文字列を文節ごとに分けたもの。空なら未確定文字列なし。
    public var segments: [String] = []
    /// 選択中の文節 (候補選択中のみ)。
    public var focus: Int?
    public var candidates: [String] = []
    public var candidateIndex = 0
    public var ghost: Ghost?

    public init() {}

    public var markedText: String { segments.joined() }
    public var isComposing: Bool { !segments.isEmpty }
}

/// 1 つの入力先に対する入力状態。メインスレッドから使う。
public final class Session {
    private enum Mode { case idle, composing, selecting }

    private let converter: Converter
    private let userModel: UserModel
    private let neural: NeuralAssist?

    /// 確定文字列を入力先へ送る。
    public var onCommit: ((String) -> Void)?
    /// キー操作によらない表示の更新 (LLM の結果が後から届いたとき)。
    public var onAsyncUpdate: (() -> Void)?
    /// LLM の結果をこの秒数だけ待ってから表示する。間に合えば表示のちらつきがなくなる。
    public var neuralDeadline: TimeInterval = 0.03
    /// 続きの先読みを出すかどうか。
    public var predictionEnabled = true
    /// 先読みに自分の書き癖を混ぜるかどうか (計測用に切れるようにしてある)。
    public var usesHabit = true
    /// 入力先のカーソルより前にある文章 (取れないアプリでは nil)。
    /// あれば自分が確定した文字列の代わりに、これを LLM の左文脈にする。端末の外には出さず、保存もしない。
    public var contextProvider: (() -> String?)?
    /// 英数字と日本語のあいだの空白 (「3 件」「Tab で」) を、変換の表記に含めて出す。確定前から見え、確定はそのとおりに入る。
    /// 空けたくないときは、候補の 2 番目の「空けない形」を選ぶ。
    public var autoSpacing = false
    /// 入力先の、未確定文字列の直前の文章 (末尾 2 文字あれば足りる)。先頭に空白が要るかを決める。
    /// nil なら、自分が確定した文字列で代える。
    public var tailProvider: (() -> String)?
    /// テスト用: LLM の処理を呼び出し元スレッドで同期実行する。
    public var runsNeuralInline = false

    /// 日本語モードのまま打った英単語を見分ける (nil なら見分けない)。
    public var mixed: MixedSegmenter?
    /// いまの打鍵列の切り分け。英字の区間がなければ nil。
    private var mixedPlan: MixedPlan?
    /// 英数キーで「ここは英字」と指定した区間 (打鍵列の中の位置)。
    private var pins: [Range<Int>] = []
    /// 英数キーを続けて押したときの、語のはじまりの候補と、いま選んでいる番号。
    private var pinCycle: (starts: [Int], index: Int, end: Int)?

    private var mode = Mode.idle
    private var composer = Composer()
    private var live: [Segment] = []
    private var ghost: Ghost?
    private var ghostSuppressed = false

    /// 候補を選んだあとに続けて打ったとき、選んだ変換を確定せずに手前に残しておく文節。Enter でまとめて確定する。
    private var held: [Segment] = []
    /// held の中で表記を消して読みと合わなくなったか (そのときは言い回しとして覚えない)。
    private var heldEdited = false
    /// 候補選択に入る前の held (Esc で戻すため) と、segments の先頭のうち held から来た数。
    private var heldBeforeSelecting: [Segment] = []
    private var heldInSelection = 0

    private var segments: [Segment] = []
    private var explicit: [Bool] = []
    private var focus = 0
    private var candidates: [Segment] = []
    /// 候補のうち、打ったとおりの英字で入力全体を置き換えるもの (F10 と同じ) の位置。
    private var wholeRawIndex: Int?
    /// 候補のうち、英字の区間を指定するもの (候補の位置 → 指定する区間と、選んだときの指定全体)。
    /// かなになった文節から英字へ戻すためのもの。選ぶと英数キーで区間を指定したのと同じになる。
    private var latinOptions: [Int: (span: Range<Int>, pins: [Range<Int>])] = [:]
    /// 候補を読み込んだときの状態。候補を選ぶたびにここから選び直す
    /// (英字の候補で文節を切り直したあとも、同じ候補の一覧を順に送れるように)。
    private var candidateBase: (segments: [Segment], explicit: [Bool], focus: Int, pins: [Range<Int>])?
    /// 候補選択に入る前の指定 (Esc で戻すため)。
    private var pinsBeforeSelecting: [Range<Int>] = []
    /// いま確定する英単語のうち、自分で英字と示さず、切り分けで英字になったもの (小文字)。
    private var autoLatin: [String] = []
    /// 直前の確定に入っていた、切り分けで英字になった語と、確定した文章の末尾からその語の終わりまでの字数。
    /// 確定してすぐ Backspace でその語まで消したら、英字にしたのが誤りだったとみなして語彙から外す。
    private var erasable: (words: [(lower: String, fromEnd: Int)], at: Double, deleted: Int)?
    /// 確定から、または前の Backspace からこの秒数のうちに消したときだけ、英字の誤りとみなす。
    static let latinEraseWindow = 5.0
    private var candidateIndex = 0

    private var leftContext = ""
    /// この入力先で続けて確定した読み。書き癖 (読みの並び) を引くための手がかり。
    private var leftReading = ""
    private var lastCommit: (text: String, time: Double)?

    private let queue = DispatchQueue(label: "tsumugi.neural", qos: .userInitiated)
    private let genLock = NSLock()
    private var generation = 0

    public init(converter: Converter, userModel: UserModel, neural: NeuralAssist? = nil) {
        self.converter = converter
        self.userModel = userModel
        self.neural = neural
    }

    // MARK: 表示

    public var view: SessionView {
        var v = SessionView()
        switch mode {
        case .idle:
            break
        case .composing:
            v.segments = spaced(held + live)
            let pending = mixedPlan?.pending ?? composer.pending
            if !pending.isEmpty { v.segments.append(pending) }
        case .selecting:
            v.segments = spaced(segments)
            v.focus = focus
            let base = candidateBase.map { ($0.segments, $0.focus) } ?? (segments, focus)
            v.candidates = candidates.map { c -> String in
                var segs = base.0
                segs[base.1] = c
                let shown = spaced(segs)[base.1]
                // 先頭の空白は候補の一覧では見えないので、印にして出す
                return shown.hasPrefix(" ") ? "␣" + shown.dropFirst() : shown
            }
            v.candidateIndex = candidateIndex
        }
        v.ghost = ghost
        return v
    }

    public var isComposing: Bool { mode != .idle }

    /// 変換の結果によらない見え方 (spec/ と突き合わせるテスト用): 状態の名前と、いま見えている文節の読み (入力中は打ちかけを含む)。
    var specView: (mode: String, reading: String) {
        switch mode {
        case .idle: return ("idle", "")
        case .composing: return ("composing", (held + live).map(\.reading).joined() + (mixedPlan?.pending ?? composer.pending))
        case .selecting: return ("selecting", segments.map(\.reading).joined())
        }
    }
    /// 直前の確定でつないだ文節の読み (テスト用)。
    private(set) var lastCommittedReading = ""

    // MARK: テスト用の見え方

    /// 候補選択中の文節 (残しておいた変換を含む)。
    var selectionSegments: [Segment] { segments }
    /// 候補選択中の文節のうち、残しておいた変換から来た数 (その後ろが、いま打った分)。
    var ownSegmentStart: Int { heldInSelection }
    /// いま打った分の打鍵列。
    var rawKeys: String { composer.raw }
    /// 英字だと指定された区間 (英数キーで示したものと、候補で英字を選んだもの)。
    var pinnedRanges: [Range<Int>] { pins }
    /// 候補のうち英字の区間を指定するものの、候補の位置 → 区間。
    var latinCandidateSpans: [Int: Range<Int>] { latinOptions.mapValues(\.span) }

    /// いま打った分の文節ごとの、打鍵列の中の区間。つなぐと打鍵列全体になる。対応が取れなければ nil。
    func ownKeyRanges() -> [Range<Int>]? {
        Self.keyRanges(Array(segments.dropFirst(heldInSelection)), raw: Array(composer.raw))
    }

    // MARK: 空白

    /// 未確定文字列の直前の文章。
    private var tail: String { tailProvider?() ?? String(leftContext.suffix(2)) }

    /// 文節ごとの表記に、英数字と日本語のあいだの空白を入れたもの。空白は、そのあとに続く文字の文節の側に付ける。
    /// 確定のときもこれをつないで入れる (見たとおりに入る)。
    func spaced(_ segs: [Segment]) -> [String] {
        let surfaces = segs.map(\.surface)
        guard autoSpacing, !segs.isEmpty else { return surfaces }
        let joined = Array(surfaces.joined())
        let filled = Spacing.spaced(String(joined))
        var owner: [Int] = []
        for (i, s) in surfaces.enumerated() { owner += Array(repeating: i, count: s.count) }
        var out = Array(repeating: "", count: segs.count)
        var k = 0
        var space = false
        for c in filled {
            // 補った空白 (元の文字列のその位置は空白ではない)
            if c == " ", k < joined.count, joined[k] != " " { space = true; continue }
            guard k < joined.count else { break }
            let i = owner[k]
            if space, !segs[i].unspaced { out[i].append(" ") }
            space = false
            out[i].append(c)
            k += 1
        }
        if let first = out.first(where: { !$0.isEmpty }), let i = out.firstIndex(of: first), !segs[i].unspaced,
           Spacing.needsSpace(after: tail, before: first, betweenWords: true) {
            out[i] = " " + out[i]
        }
        return out
    }

    /// 英字入力モード (英数キー)。入力中に切り替えても確定せず、以降の打鍵を半角のまま足す。
    /// 何も入力していないときは、打鍵はアプリへそのまま渡す。
    public private(set) var directInput = false

    public func setDirectInput(_ on: Bool) {
        guard on != directInput else { return }
        directInput = on
        composer.direct = on
        if on { dismissGhost() }
        if mode == .composing { refreshComposition() }
    }

    // MARK: キー入力

    /// - Returns: キーを処理したら true。false のときは入力先のアプリに渡す。
    @discardableResult
    public func handle(_ key: Key) -> Bool {
        switch mode {
        case .idle: return handleIdle(key)
        case .composing: return handleComposing(key)
        case .selecting: return handleSelecting(key)
        }
    }

    private func handleIdle(_ key: Key) -> Bool {
        if directInput {
            dismissGhost()
            leftContext = ""
            leftReading = ""
            return false
        }
        switch key {
        case .tab:
            guard let g = ghost else { return false }
            commit(ghost: g)
            return true
        case .escape:
            guard ghost != nil else { return false }
            dismissGhost()
            return true
        case .char(let c):
            // 数字や記号も、かなと同じく入力中にする (既定は半角のまま、Space で全角などに変えられる)
            erasable = nil
            ghost = nil
            ghostSuppressed = false
            syncContext(appending: "")
            mode = .composing
            composer.input(c)
            refreshComposition()
            return true
        default:
            dismissGhost()
            if key == .backspace { eraseCommitted() } else { erasable = nil }
            if key == .enter || key == .backspace { leftContext = ""; leftReading = ""; lastCommit = nil }
            return false
        }
    }

    /// 確定した直後に、入力先で Backspace を押した (アプリが 1 字消す)。英字にされた語まで消したら、その語を英字にしにくくする。
    private func eraseCommitted() {
        guard var e = erasable else { return }
        let now = userModel.now()
        guard now - e.at <= Self.latinEraseWindow else { erasable = nil; return }
        e.deleted += 1
        e.at = now
        for w in e.words where e.deleted > w.fromEnd { mixed?.lexicon.reject(w.lower) }
        e.words.removeAll { e.deleted > $0.fromEnd }
        erasable = e.words.isEmpty ? nil : e
    }

    private func handleComposing(_ key: Key) -> Bool {
        switch key {
        case .char(let c):
            pinCycle = nil
            composer.input(c)
            refreshComposition()
        case .backspace where composer.isEmpty && !held.isEmpty:
            // 残しておいた変換は、確定した文字と同じように 1 字ずつ消す
            held[held.count - 1].surface.removeLast()
            if held[held.count - 1].surface.isEmpty { held.removeLast() } else { heldEdited = true }
            refreshComposition()
        case .backspace:
            pinCycle = nil
            composer.backspace()
            let length = composer.raw.count
            pins.removeAll { $0.upperBound > length }
            refreshComposition()
        case .enter:
            finalizeLive()
            undoHastyChoices(live)
            learnLatin(live)
            commit(live, reading: commitReading(live))
        case .tab:
            if let g = ghost { commit(ghost: g) }
        case .escape:
            if ghost != nil {
                ghost = nil
                ghostSuppressed = true
                bumpGeneration()
            } else {
                // 1 回目は打っている途中の分を、もう一度押すと残しておいた変換も取り消す
                if composer.isEmpty { held = []; heldEdited = false }
                composer.clear()
                pins = []
                pinCycle = nil
                refreshComposition()
            }
        case .space where directInput, .shiftSpace where directInput:
            composer.input(" ")
            refreshComposition()
        case .space, .shiftSpace, .down:
            // 1 回目は候補を開くだけで、いまの変換を選んだままにする (合っている変換を押し流さない)。
            // 次の候補へ進むのは 2 回目から。
            finalizeLive()
            enterSelecting()
        case .left, .right, .shiftLeft, .shiftRight:
            finalizeLive()
            enterSelecting()
            if key == .left { focus = segments.count - 1; loadCandidates() }
            if key == .shiftLeft || key == .shiftRight { _ = handleSelecting(key) }
        case .latin where mixed != nil && !directInput:
            pinTail()
        case .hiragana, .katakana, .latin:
            finalizeLive()
            transliterate(key)
        case .up:
            break
        }
        return true
    }

    /// 英数キー: 末尾を英単語として扱う。続けて押すと、語のはじまりを別の候補に変える。
    /// 候補が尽きたら、これまでどおり全体を英字にする。
    private func pinTail() {
        guard let mixed else { return }
        let raw = composer.raw
        if var cycle = pinCycle, cycle.end == raw.count {
            pins.removeAll { $0.upperBound == cycle.end }
            cycle.index += 1
            guard cycle.index < cycle.starts.count else {
                pinCycle = nil
                finalizeLive()
                transliterate(.latin)
                return
            }
            pinCycle = cycle
            pins.append(cycle.starts[cycle.index]..<cycle.end)
        } else {
            let fixed = pins.filter { $0.upperBound < raw.count }
            let starts = mixed.tailStarts(raw: raw, pins: fixed)
            guard let first = starts.first else {
                finalizeLive()
                transliterate(.latin)
                return
            }
            pins = fixed + [first..<raw.count]
            pinCycle = (starts, 0, raw.count)
        }
        refreshComposition()
    }

    private static func isLatin(_ seg: Segment) -> Bool {
        // 英単語と、_ でつながった識別子 (is_editable)
        !seg.reading.isEmpty && seg.reading.contains(where: \.isLetter)
            && seg.reading.allSatisfy { $0.isASCII && ($0.isLetter || $0 == "'" || $0 == "_" || ($0.isNumber && seg.reading.contains("_"))) }
    }

    /// 確定した英単語を語彙に入れる。自分で英字だと示した語 (大文字・英数キー) は、すぐ使えるようにする。
    private func learnLatin(_ committed: [Segment]) {
        guard let mixed, !userModel.isPaused else { return }
        var at = 0
        let raw = Array(composer.raw)
        for seg in committed where Self.isLatin(seg) && seg.surface.allSatisfy(\.isASCII) {
            // 打鍵列の中の位置を探して、指定された区間かどうかを見る
            var pinned = false
            if let r = Self.find(Array(seg.reading), in: raw, from: at) {
                pinned = pins.contains { $0 == r }
                at = r.upperBound
            }
            let explicit = pinned || seg.reading.contains(where: \.isUppercase)
            mixed.lexicon.learn(seg.surface, weight: explicit ? 2 : 1)
            if !explicit { autoLatin.append(seg.surface.lowercased()) }
        }
    }

    private static func find(_ needle: [Character], in hay: [Character], from: Int) -> Range<Int>? {
        guard !needle.isEmpty, hay.count >= needle.count, from <= hay.count - needle.count else { return nil }
        for i in from...(hay.count - needle.count) where Array(hay[i..<(i + needle.count)]) == needle { return i..<(i + needle.count) }
        return nil
    }

    /// 学習に渡す読み。英字まじりのときは、言い回しとしては覚えない (読みがかなにならないため)。
    private func commitReading(_ committed: [Segment]) -> String? {
        committed.contains(where: Self.isLatin) ? nil : composer.kana
    }

    /// 切り分けた区間を文節に直す。
    private func segments(for plan: MixedPlan) -> [Segment] {
        let unk = converter.dictionary.unknownId
        var out: [Segment] = []
        for piece in plan.pieces {
            if piece.isEnglish {
                out.append(Segment(reading: piece.raw, surface: piece.text, lid: unk, rid: unk, cost: 3000))
            } else {
                out += converter.convert(piece.text).first?.segments ?? []
            }
        }
        return out
    }

    private func handleSelecting(_ key: Key) -> Bool {
        switch key {
        case .space, .down, .tab:
            moveCandidate(1)
        case .shiftSpace, .up:
            moveCandidate(-1)
        case .left:
            focus = (focus + segments.count - 1) % segments.count
            loadCandidates()
        case .right:
            focus = (focus + 1) % segments.count
            loadCandidates()
        case .shiftLeft:
            resizeFocused(-1)
        case .shiftRight:
            resizeFocused(1)
        case .enter:
            commitSelection()
        case .escape, .backspace:
            // 変換前の入力中の状態に戻る (候補で英字を選んで指定した区間も取り消す)
            mode = .composing
            held = heldBeforeSelecting
            pins = pinsBeforeSelecting
            pinCycle = nil
            refreshComposition()
        case .hiragana, .katakana, .latin:
            transliterate(key)
        case .char(let c):
            if let d = c.wholeNumberValue, c.isASCII, (1...9).contains(d) {
                let page = candidateIndex / 9 * 9
                if page + d - 1 < candidates.count {
                    select(page + d - 1)
                    // 最後の文節でも確定はしない (確定は Enter で)
                    if focus < segments.count - 1 {
                        focus += 1
                        loadCandidates()
                    }
                }
            } else {
                // 文字を打ち始めたら、選んだ変換は確定せずに残し、そのあとに続けて入力する
                holdSelection()
                return handleComposing(key)
            }
        }
        return true
    }

    // MARK: 入力中 (ライブ変換)

    private func refreshComposition() {
        if composer.isEmpty && !held.isEmpty {
            mode = .composing
            live = []
            mixedPlan = nil
            ghost = nil
            bumpGeneration()
            return
        }
        if composer.isEmpty {
            mode = .idle
            live = []
            ghost = nil
            bumpGeneration()
            return
        }
        mixedPlan = directInput ? nil : mixed?.plan(raw: composer.raw, pins: pins)
        if let plan = mixedPlan {
            // 英字まじり: 区間ごとに変換する。先読みは出さない
            live = segments(for: plan)
            ghost = nil
            scheduleNeural(reading: "", plan: plan)
            return
        }
        let reading = composer.kana
        live = reading.isEmpty ? [] : (converter.convert(reading).first?.segments ?? [])
        if ghostSuppressed || !predictionEnabled || directInput {
            ghost = nil
        } else if composer.pending.isEmpty {
            if let phrase = userModel.completePhrase(readingPrefix: reading) {
                ghost = Ghost(text: phrase.surface, reading: phrase.reading, source: .history)
            } else if let g = ghost, g.reading.hasPrefix(reading), g.reading.count > reading.count {
                // 先読みどおりに打ち進めている間は、同じ先読みを出したままにする (ちらつかせない)
            } else {
                ghost = nil
            }
        } else if let g = ghost,
                  !g.reading.hasPrefix(reading) || !Romaji.isTyping(composer.pending, toward: String(g.reading.dropFirst(reading.count))) {
            // 打ちかけのローマ字が先読みと食い違ったら、すぐに消す
            ghost = nil
        }
        scheduleNeural(reading: reading)
    }

    /// 変換・確定の前に、打ちかけのローマ字を確定させて読みを固める。
    private func finalizeLive() {
        if !directInput, let mixed, let plan = mixed.plan(raw: composer.raw, pins: pins, final: true) {
            let changed = plan != mixedPlan
            mixedPlan = plan
            if changed {
                live = segments(for: plan)
                scheduleNeural(reading: "", plan: plan)
            }
            return
        }
        let wasMixed = mixedPlan != nil
        mixedPlan = nil
        guard !composer.pending.isEmpty || wasMixed else { return }
        composer.flush()
        let reading = composer.kana
        live = converter.convert(reading).first?.segments ?? []
        scheduleNeural(reading: reading, predict: false)
    }

    @discardableResult
    private func bumpGeneration() -> Int {
        genLock.lock(); defer { genLock.unlock() }
        generation += 1
        return generation
    }

    private func isCurrent(_ gen: Int) -> Bool {
        genLock.lock(); defer { genLock.unlock() }
        return generation == gen
    }

    /// LLM に変換の見直しと続きの予測を頼む。
    private func scheduleNeural(reading: String, predict: Bool = true, plan: MixedPlan? = nil) {
        let gen = bumpGeneration()
        guard let neural, !reading.isEmpty || plan != nil else { return }
        let context = String((leftContext + held.map(\.surface).joined()).suffix(Self.contextWindow))
        let habit = habitHint()
        let wantsPrediction = plan == nil && predict && predictionEnabled && !directInput && ghost == nil && !ghostSuppressed && composer.pending.isEmpty
        let unk = converter.dictionary.unknownId
        let converter = self.converter
        let cancelled = { [weak self] in !(self?.isCurrent(gen) ?? false) }

        let refine: () -> [Segment]? = {
            if let plan {
                // 英字まじり: かなの区間ごとに、手前の文章 (英単語を含む) を文脈にして見直す
                var out: [Segment] = []
                var left = context
                var improved = false
                for piece in plan.pieces {
                    if cancelled() { return nil }
                    var segs: [Segment]
                    if piece.isEnglish {
                        segs = [Segment(reading: piece.raw, surface: piece.text, lid: unk, rid: unk, cost: 3000)]
                    } else {
                        segs = converter.convert(piece.text).first?.segments ?? []
                        if piece.text.count >= 2,
                           let o = neural.convert(reading: piece.text, leftContext: left, isCancelled: cancelled),
                           let conv = converter.match(reading: piece.text, surface: o) {
                            segs = conv.segments
                            improved = true
                        }
                    }
                    out += segs
                    left = Spacing.spaced(left + segs.map(\.surface).joined())
                }
                return improved ? out : nil
            }
            guard reading.count >= 2, !cancelled(),
                  let out = neural.convert(reading: reading, leftContext: context, isCancelled: cancelled),
                  let conv = converter.match(reading: reading, surface: out) else { return nil }
            return conv.segments
        }
        let predictGhost: () -> Ghost? = {
            guard wantsPrediction, !cancelled(),
                  let p = neural.predict(readingPrefix: reading, leftContext: context, habit: habit, isCancelled: cancelled),
                  p.reading.count >= reading.count + 2 else { return nil }
            var text = converter.convert(p.reading).first?.text
            if let out = neural.convert(reading: p.reading, leftContext: context, isCancelled: cancelled),
               converter.match(reading: p.reading, surface: out) != nil {
                text = out
            }
            return text.map { Ghost(text: $0, reading: p.reading, source: .neural) }
        }

        if runsNeuralInline {
            if let r = refine() { applyRefined(r) }
            if let g = predictGhost() { ghost = g }
            return
        }

        // 変換の見直しは締め切りまで待ち、間に合えば最初からその結果を表示する
        let box = ResultBox()
        let done = DispatchSemaphore(value: 0)
        queue.async { [weak self] in
            let refined = refine()
            box.set(refined)
            done.signal()
            if box.timedOut, let refined {
                DispatchQueue.main.async {
                    guard let self, self.isCurrent(gen), self.mode == .composing else { return }
                    self.applyRefined(refined)
                    self.onAsyncUpdate?()
                }
            }
            if let g = predictGhost() {
                DispatchQueue.main.async {
                    guard let self, self.isCurrent(gen), self.mode == .composing else { return }
                    self.ghost = g
                    self.onAsyncUpdate?()
                }
            }
        }
        if done.wait(timeout: .now() + neuralDeadline) == .success {
            if let refined = box.value { applyRefined(refined) }
        } else {
            box.markTimedOut()
            // 待っている間に終わっていた場合を拾う
            if let refined = box.value { applyRefined(refined) }
        }
    }

    /// LLM の変換を採用する。ただし、ユーザーが自分で覚えさせた表記は上書きしない。
    private func applyRefined(_ refined: [Segment]) {
        let text = refined.map(\.surface).joined()
        for seg in live where seg.learned && !text.contains(seg.surface) { return }
        live = refined
    }

    // MARK: 候補選択

    private func enterSelecting() {
        bumpGeneration()
        ghost = nil
        mode = .selecting
        heldBeforeSelecting = held
        pinsBeforeSelecting = pins
        heldInSelection = held.count
        segments = held + live
        held = []
        explicit = Array(repeating: false, count: segments.count)
        // 残しておいた変換のあとの、いま打った分の先頭から選ぶ
        focus = min(heldInSelection, segments.count - 1)
        loadCandidates()
    }

    private func loadCandidates() {
        guard focus < segments.count else { return }
        let current = segments[focus]
        candidateBase = (segments, explicit, focus, pins)
        latinOptions = [:]
        if Self.isLatin(current) {
            // 英単語: 表記の違いと、かなとして変換したもの
            let raw = current.reading
            var list = [current]
            let unk = converter.dictionary.unknownId
            var forms = [mixed?.form(raw.lowercased()) ?? raw, raw, raw.lowercased(), raw.prefix(1).uppercased() + raw.dropFirst().lowercased(), raw.uppercased()]
            var kana = Composer()
            for c in raw.lowercased() { kana.input(c) }
            kana.flush()
            if !kana.kana.contains(where: \.isASCII) {
                forms += converter.convert(kana.kana).prefix(1).map(\.text) + [kana.kana, kana.kana.katakana]
            }
            for f in forms where !list.contains(where: { $0.surface == f }) {
                list.append(Segment(reading: raw, surface: f, lid: unk, rid: unk, cost: 3000))
            }
            candidates = list
            candidateIndex = 0
            addSpacingVariant()
            addWholeRaw()
            return
        }
        var list = converter.segmentCandidates(current.reading)
        if let i = list.firstIndex(where: { $0.surface == current.surface }) {
            list.remove(at: i)
        }
        list.insert(current, at: 0)
        // 数字・記号だけの文節は、全角と半角を 2 番目の候補に出す (2026 ⇄ ２０２６、（ ⇄ ()。
        // 英数字に隣り合う記号を含む文節は、その記号を半角にした形を出す (3。14 → 3.14)
        if let other = Width.toggled(current.surface) ?? Width.halvedNearAlnum(current.surface) {
            list.removeAll { $0.surface == other }
            list.insert(Segment(reading: current.reading, surface: other, lid: current.lid, rid: current.rid, cost: current.cost), at: 1)
        }
        candidates = list
        candidateIndex = 0
        addSpacingVariant()
        addLatinOptions()
        addWholeRaw()
    }

    /// かなの文節に、その文節の打鍵から作れる英字を候補として足す (英字の文節にかなの候補を出すのと対称に)。
    /// 文節の打鍵そのもの (打ったとおりの英字) を最初のページの最後に、文節 (と、その次の文節にまたがる部分) の打鍵のうち
    /// 英単語らしい区間を確からしい順に 2 つまで、候補の後ろに出す。上位 8 つの変換は変わらない。費用は並べ順にだけ使う。
    private func addLatinOptions() {
        guard let mixed, !directInput, focus >= heldInSelection, focus < segments.count else { return }
        let raw = Array(composer.raw)
        guard let ranges = Self.keyRanges(Array(segments.dropFirst(heldInSelection)), raw: raw) else { return }
        let k = focus - heldInSelection
        let r = ranges[k]
        func letters(_ x: Range<Int>) -> Bool { raw[x].allSatisfy { $0.isASCII && $0.isLetter } }
        guard !r.isEmpty, letters(r) else { return }
        // 文節の境目をまたぐ語 (まい｜んです の main) のため、次の文節の打鍵まで見る
        var window = r
        if k + 1 < ranges.count, !ranges[k + 1].isEmpty, letters(ranges[k + 1]) { window = r.lowerBound..<ranges[k + 1].upperBound }
        let lower = raw.map { Character($0.lowercased()) }
        var spans: [Range<Int>] = []
        for lo in window.lowerBound..<r.upperBound {
            for hi in (lo + 2)...max(lo + 2, min(window.upperBound, lo + 20)) where hi <= window.upperBound && hi > r.lowerBound {
                if mixed.isWordLike(String(lower[lo..<hi])) { spans.append(lo..<hi) }
            }
        }
        let rawText = String(raw)
        var options: [(span: Range<Int>, pins: [Range<Int>], surface: String, cost: Double)] = []
        for span in [r] + spans where !options.contains(where: { $0.span == span }) {
            let newPins = pins.filter { !$0.overlaps(span) } + [span]
            guard let plan = mixed.plan(raw: rawText, pins: newPins, final: true) else { continue }
            let segs = segments(for: plan)
            guard let newRanges = Self.keyRanges(segs, raw: raw) else { continue }
            // この文節の場所に見える表記: 切り直した文節のうち、この文節か指定する区間に重なるもの
            let cover = min(r.lowerBound, span.lowerBound)..<max(r.upperBound, span.upperBound)
            let surface = zip(segs, newRanges).filter { $0.1.overlaps(cover) }.map(\.0.surface).joined()
            options.append((span, newPins, surface, mixed.cost(of: plan)))
        }
        guard let asTyped = options.first(where: { $0.span == r }) else { return }
        // 打ったとおりの英字 (この文節の打鍵そのもの) は、費用によらず最初のページの最後 (9 番目。候補が少なければ末尾) に置く。
        // 英単語らしい区間は確からしい 2 つまでを、そのあとに置く (単語表の珍しい語や活用形の当てはめ: ま|indes|う、maind|エス を並べない)
        let words = options.filter { $0.span != r }.sorted { $0.cost < $1.cost }.prefix(2)
        let unk = converter.dictionary.unknownId
        func make(_ o: (span: Range<Int>, pins: [Range<Int>], surface: String, cost: Double)) -> Segment {
            Segment(reading: segments[focus].reading, surface: o.surface, lid: unk, rid: unk, cost: 6000)
        }
        var added: [(Segment, (span: Range<Int>, pins: [Range<Int>]))] = []
        for o in [asTyped] + words where !candidates.contains(where: { $0.surface == o.surface }) && !added.contains(where: { $0.0.surface == o.surface }) {
            added.append((make(o), (o.span, o.pins)))
        }
        guard !added.isEmpty else { return }
        var list = candidates
        var at = min(Self.candidatesPerPage - 1, list.count)
        if added[0].1.span == r {
            list.insert(added[0].0, at: at)
            latinOptions[at] = added[0].1
            added.removeFirst()
        }
        at = list.count
        for (seg, option) in added {
            latinOptions[at] = option
            list.append(seg)
            at += 1
        }
        candidates = list
    }

    /// 候補の 1 ページの数 (数字キーで選べる数)。
    static let candidatesPerPage = 9

    /// 文節ごとの、打鍵列の中の区間。英字の文節は読みが打鍵そのもの。続いたかなの文節は、その打鍵をかなにしたものが
    /// 読みをつないだものになる区間を探し、かなと打鍵の組 (Composer の単位) の境目で文節ごとに分ける。
    /// 単位の途中で文節が切れていたら (き|ゃ)、その単位は前の文節に入れる。対応が取れなければ nil。
    static func keyRanges(_ segs: [Segment], raw: [Character]) -> [Range<Int>]? {
        var out: [Range<Int>] = []
        var at = 0
        var i = 0
        while i < segs.count {
            if isLatin(segs[i]) {
                let word = Array(segs[i].reading)
                guard at + word.count <= raw.count, Array(raw[at..<(at + word.count)]) == word else { return nil }
                out.append(at..<(at + word.count))
                at += word.count
                i += 1
                continue
            }
            var j = i
            while j < segs.count, !isLatin(segs[j]) { j += 1 }
            let target = segs[i..<j].map(\.reading).joined()
            let next = j < segs.count ? Array(segs[j].reading) : nil
            var c = Composer()
            var e = at
            var found: (end: Int, units: [(kana: String, raw: String)])?
            while e < raw.count {
                c.input(raw[e])
                e += 1
                var f = c
                f.flush()
                guard f.kana.count <= target.count + 2 else { break }
                guard f.kana == target else { continue }
                let fits = next.map { n in e + n.count <= raw.count && Array(raw[e..<(e + n.count)]) == n } ?? (e == raw.count)
                if fits { found = (e, f.unitPieces); break }
            }
            guard let found else { return nil }
            // 文節の終わり (かなの字数) ごとに、そこまでに始まった単位の打鍵を数える
            var unitIndex = 0, kanaAt = 0, rawAt = at
            var kanaEnd = 0
            for k in i..<(j - 1) {
                kanaEnd += segs[k].reading.count
                let start = rawAt
                while unitIndex < found.units.count, kanaAt < kanaEnd {
                    kanaAt += found.units[unitIndex].kana.count
                    rawAt += found.units[unitIndex].raw.count
                    unitIndex += 1
                }
                out.append(start..<rawAt)
            }
            out.append(rawAt..<found.end)
            at = found.end
            i = j
        }
        guard at == raw.count else { return nil }
        return out
    }

    /// 英字・数字・記号を打った入力では、打ったとおりの英字 (F10 と同じもの) を、いま打った分の先頭の文節の最後の候補に出す。
    /// 英字とかなの切り分けや記号の扱いを外したときに、候補から戻せるように。
    private func addWholeRaw() {
        wholeRawIndex = nil
        let raw = composer.raw
        guard focus == heldInSelection, focus < segments.count, !raw.isEmpty,
              raw.contains(where: { !($0.isASCII && $0.isLetter && $0.isLowercase) }) || segments[focus...].contains(where: Self.isLatin)
        else { return }
        let own = segments[focus...]
        guard own.map(\.surface).joined() != raw, !candidates.contains(where: { $0.surface == raw && own.count == 1 }) else { return }
        let unk = converter.dictionary.unknownId
        candidates.append(Segment(reading: own.map(\.reading).joined(), surface: raw, lid: unk, rid: unk, cost: 6000))
        wholeRawIndex = candidates.count - 1
    }

    /// いまの文節に空白が入るなら、空けない形 (空けないものを選んでいたなら空ける形) を 2 番目の候補に出す。
    private func addSpacingVariant() {
        guard autoSpacing, let current = candidates.first else { return }
        var other = current
        other.unspaced.toggle()
        var a = segments, b = segments
        a[focus] = current
        b[focus] = other
        guard spaced(a)[focus] != spaced(b)[focus] else { return }
        candidates.insert(other, at: min(1, candidates.count))
    }

    private func moveCandidate(_ delta: Int) {
        guard !candidates.isEmpty else { return }
        select((candidateIndex + delta + candidates.count) % candidates.count)
    }

    private func select(_ index: Int) {
        // 候補を読み込んだときの状態から選び直す (前に選んだ英字の候補で切り直した文節を戻す)
        if let base = candidateBase, segments.count != base.segments.count || pins != base.pins {
            segments = base.segments
            explicit = base.explicit
            focus = base.focus
            pins = base.pins
        }
        if let option = latinOptions[index] {
            // 英数キーで区間を指定したのと同じ: 指定を足して切り分け直す。英字の文節にいる
            candidateIndex = index
            pins = option.pins
            pinCycle = nil
            guard let mixed, let plan = mixed.plan(raw: composer.raw, pins: pins, final: true) else { return }
            mixedPlan = plan
            let segs = segments(for: plan)
            segments = Array(segments[..<heldInSelection]) + segs
            explicit = Array(explicit[..<heldInSelection]) + Array(repeating: false, count: segs.count)
            let ranges = Self.keyRanges(segs, raw: Array(composer.raw)) ?? []
            focus = heldInSelection + (ranges.firstIndex { $0.contains(option.span.lowerBound) } ?? 0)
            return
        }
        if index == wholeRawIndex {
            // 入力全体を打ったとおりの英字 1 つにまとめる
            segments = Array(segments[..<focus]) + [candidates[index]]
            explicit = Array(explicit[..<focus]) + [false]
            loadCandidates()
            return
        }
        candidateIndex = index
        if segments[focus].surface != candidates[index].surface {
            segments[focus] = candidates[index]
            explicit[focus] = true
        } else {
            // 空白の有無だけが違う候補: 変換を選び直したことにはしない
            segments[focus].unspaced = candidates[index].unspaced
        }
    }

    /// 選択中の文節を伸び縮みさせ、右側を変換し直す。
    private func resizeFocused(_ delta: Int) {
        // 英単語を含む並びは、伸び縮みさせない (読みがかなでないため)
        guard !segments[focus...].contains(where: Self.isLatin) else { return }
        let reading = Array(segments[focus...].map(\.reading).joined())
        let newLength = segments[focus].reading.count + delta
        guard newLength >= 1, newLength <= reading.count else { return }
        let head = String(reading[..<newLength])
        let tail = String(reading[newLength...])
        guard let first = converter.segmentCandidates(head, limit: 1).first else { return }
        let rest = tail.isEmpty ? [] : (converter.convert(tail, leftRid: first.rid).first?.segments ?? [])
        segments = Array(segments[..<focus]) + [first] + rest
        // 区切りを直した文節は、選び直したものとして覚える (次から同じ区切りで変換されるように)
        explicit = Array(explicit[..<focus]) + [true] + Array(repeating: false, count: rest.count)
        loadCandidates()
    }

    /// ひらがな・カタカナ・英数への直接変換。
    private func transliterate(_ key: Key) {
        let reading = mode == .selecting ? segments.map(\.reading).joined() : composer.kana
        guard !reading.isEmpty else { return }
        let surface: String
        switch key {
        case .katakana: surface = reading.katakana
        case .latin: surface = composer.raw
        default: surface = reading
        }
        let unk = converter.dictionary.unknownId
        let converted = Segment(reading: reading, surface: surface, lid: unk, rid: unk, cost: 6000)
        bumpGeneration()
        ghost = nil
        if mode == .selecting {
            segments = [converted]
            explicit = [key != .latin]
            focus = 0
        } else {
            // 入力中: 残しておいた変換は、その前の文節として見せたまま候補選択にする (Esc で戻せるように覚えておく)。
            // 見せずに残すと、Enter で見えていない文字まで確定し、Esc で消えてしまう
            heldBeforeSelecting = held
            heldInSelection = held.count
            segments = held + [converted]
            explicit = Array(repeating: false, count: held.count) + [key != .latin]
            focus = held.count
            held = []
        }
        mode = .selecting
        loadCandidates()
    }

    private func commitSelection() {
        learnSelection()
        let latin = segments.contains(where: Self.isLatin)
        commit(segments, reading: latin || heldEdited ? nil : segments.map(\.reading).joined())
    }

    /// 選んだ変換を確定せずに残し、入力中に戻る。
    private func holdSelection() {
        learnSelection()
        held = segments
        segments = []
        candidates = []
        wholeRawIndex = nil
        latinOptions = [:]
        candidateBase = nil
        composer.clear()
        mixedPlan = nil
        pins = []
        pinCycle = nil
        live = []
        ghost = nil
        ghostSuppressed = false
        mode = .composing
    }

    /// 選び直した変換を覚える。同じ文節を二度覚えないよう、覚えたものは選び直していない扱いに戻す。
    private func learnSelection() {
        undoHastyChoices(segments)
        let now = userModel.now()
        learnLatin(Array(segments.dropFirst(heldInSelection)))
        heldInSelection = 0
        for (i, seg) in segments.enumerated() where explicit[i] {
            if Self.isLatin(seg) {
                // 英字にされたのをかなに直した: その語は英字にしにくくする
                if !seg.surface.allSatisfy(\.isASCII) { mixed?.lexicon.reject(seg.reading.lowercased()) }
                continue
            }
            let top = converter.segmentCandidates(seg.reading, limit: 12).map(\.cost).min() ?? seg.cost
            userModel.learnChoice(reading: seg.reading, surface: seg.surface, lid: seg.lid, rid: seg.rid, cost: seg.cost, topCost: top)
            recentChoices.append((seg.reading, seg.surface, now))
        }
        explicit = Array(repeating: false, count: segments.count)
    }

    /// 選んで覚えた変換を、この秒数のうちに同じ読みで別の表記に直したら、選び間違いとして忘れる。
    public static let redoWindow: Double = 60
    private var recentChoices: [(reading: String, surface: String, time: Double)] = []

    /// 少し前に選んだ変換と同じ読みを、別の表記で確定しようとしていたら、前の選択を学習から外す。
    /// 例: Space の押しすぎで「この」を「子の」で確定 → 消して打ち直し「この」で確定 → 「子の」を忘れる。
    private func undoHastyChoices(_ committed: [Segment]) {
        let now = userModel.now()
        recentChoices.removeAll { now - $0.time > Self.redoWindow }
        guard !recentChoices.isEmpty else { return }
        for seg in committed {
            recentChoices.removeAll { choice in
                guard choice.reading == seg.reading, choice.surface != seg.surface else { return false }
                userModel.unlearnChoice(reading: choice.reading, surface: choice.surface)
                return true
            }
        }
    }

    // MARK: 確定

    private func commit(ghost g: Ghost) {
        let unk = converter.dictionary.unknownId
        commit([Segment(reading: g.reading, surface: g.text, lid: unk, rid: unk, cost: 0)], reading: g.reading)
    }

    /// - Parameter reading: nil なら、言い回しや書き癖としては覚えない (英字まじりの確定)。
    private func commit(_ parts: [Segment], reading: String?) {
        // 残しておいた変換も一緒に確定する
        let heldLatin = held.contains(where: Self.isLatin)
        let reading = heldEdited || heldLatin ? nil : reading.map { held.map(\.reading).joined() + $0 }
        let all = held + parts
        lastCommittedReading = all.map(\.reading).joined()
        // 学習には空白を入れない表記を、入力先には見せていたとおりの表記を使う
        let text = all.map(\.surface).joined()
        let pieces = spaced(all)
        let shown = pieces.joined()
        erasable = nil
        if !autoLatin.isEmpty {
            var words: [(String, Int)] = []
            var end = 0
            for (seg, piece) in zip(all, pieces) {
                end += piece.count
                let lower = seg.surface.lowercased()
                if Self.isLatin(seg), autoLatin.contains(lower) { words.append((lower, shown.count - end)) }
            }
            if !words.isEmpty { erasable = (words, userModel.now(), 0) }
            autoLatin = []
        }
        held = []
        heldEdited = false
        heldBeforeSelecting = []
        let gen = bumpGeneration()
        composer.clear()
        mixedPlan = nil
        pins = []
        pinCycle = nil
        mode = .idle
        live = []
        segments = []
        candidates = []
        wholeRawIndex = nil
        latinOptions = [:]
        candidateBase = nil
        ghostSuppressed = false
        ghost = nil
        guard !text.isEmpty else { return }
        onCommit?(shown)
        let now = userModel.now()
        let previous = lastCommit.flatMap { now - $0.time < 30 ? $0.text : nil }
        if let reading {
            userModel.recordCommit(reading: reading, surface: text, previous: previous)
            userModel.recordReading(reading, continues: previous != nil)
            leftReading = String((leftReading + reading).suffix(UserModel.maxHabitOrder))
        } else {
            leftReading = ""
        }
        lastCommit = (text, now)
        syncContext(appending: shown)

        // 続けて入力しそうな句を先読みする
        guard predictionEnabled else { return }
        if let next = userModel.nextPhrase(after: text) {
            ghost = Ghost(text: next.surface, reading: next.reading, source: .history)
            return
        }
        guard let neural else { return }
        let context = leftContext
        let habit = habitHint()
        let converter = self.converter
        let cancelled = { [weak self] in !(self?.isCurrent(gen) ?? false) }
        let work: () -> Ghost? = {
            guard let p = neural.predict(readingPrefix: "", leftContext: context, habit: habit, isCancelled: cancelled),
                  p.reading.count >= 3, p.confidence >= 0.45 else { return nil }
            var out = converter.convert(p.reading).first?.text
            if let o = neural.convert(reading: p.reading, leftContext: context, isCancelled: cancelled),
               converter.match(reading: p.reading, surface: o) != nil {
                out = o
            }
            return out.map { Ghost(text: $0, reading: p.reading, source: .neural) }
        }
        if runsNeuralInline {
            ghost = work()
            return
        }
        queue.async { [weak self] in
            guard let g = work() else { return }
            DispatchQueue.main.async {
                guard let self, self.isCurrent(gen), self.mode == .idle else { return }
                self.ghost = g
                self.onAsyncUpdate?()
            }
        }
    }

    /// 左文脈を最新にする。入力先の文章が読めるならそれを使い、読めなければ自分が確定した文字列をつなぐ。
    /// - Parameter text: いま確定した文字列。入力先への反映が遅れるアプリでも文脈に含める。
    private func syncContext(appending text: String) {
        if let doc = contextProvider?() {
            leftContext = doc.hasSuffix(text) ? doc : doc + text
        } else {
            leftContext += text
        }
        leftContext = String(leftContext.suffix(Self.contextWindow))
    }

    private static let contextWindow = 300

    /// LLM が読みの続きを 1 文字ずつ予測するときに、自分の書き癖を混ぜるための関数。
    private func habitHint() -> HabitHint? {
        guard usesHabit else { return nil }
        let userModel = self.userModel
        let before = leftReading
        return { soFar in userModel.habit(after: before + soFar) }
    }

    private func dismissGhost() {
        if ghost != nil {
            ghost = nil
            bumpGeneration()
        }
    }

    /// 入力先が切り替わるときなどに、未確定文字列をそのまま確定する。
    public func commitAll() {
        switch mode {
        case .idle: break
        case .composing:
            finalizeLive()
            learnLatin(live)
            commit(live, reading: commitReading(live))
        case .selecting:
            commitSelection()
        }
        dismissGhost()
    }

    /// 文脈を忘れる (入力先が変わったとき)。
    public func resetContext() {
        erasable = nil
        leftContext = ""
        leftReading = ""
        lastCommit = nil
        dismissGhost()
    }
}

/// バックグラウンドの結果を締め切りつきで受け取るための箱。
private final class ResultBox {
    private let lock = NSLock()
    private var stored: [Segment]?
    private var timeout = false

    var value: [Segment]? {
        lock.lock(); defer { lock.unlock() }
        return stored
    }

    var timedOut: Bool {
        lock.lock(); defer { lock.unlock() }
        return timeout
    }

    func set(_ v: [Segment]?) {
        lock.lock(); defer { lock.unlock() }
        stored = v
    }

    func markTimedOut() {
        lock.lock(); defer { lock.unlock() }
        timeout = true
    }
}

/// 数字・記号の全角と半角。
enum Width {
    /// ローマ字の表で全角にしている記号のうち、全角形 (U+FF01〜) でないもの。
    private static let specials: [Character: Character] = [
        "、": ",", "。": ".", "・": "/", "「": "[", "」": "]", "〜": "~", "ー": "-", "”": "\"",
    ]
    private static let specialsBack = Dictionary(uniqueKeysWithValues: specials.map { ($1, $0) })

    static func toHalf(_ c: Character) -> Character? {
        if let h = specials[c] { return h }
        guard c.unicodeScalars.count == 1, let v = c.unicodeScalars.first?.value, (0xFF01...0xFF5E).contains(v) else { return nil }
        return Character(Unicode.Scalar(v - 0xFEE0)!)
    }

    static func toFull(_ c: Character) -> Character? {
        guard let a = c.asciiValue, (0x21...0x7E).contains(a) else { return nil }
        if !c.isNumber, let f = specialsBack[c], c != "-" { return f }
        return Character(Unicode.Scalar(UInt32(a) + 0xFEE0)!)
    }

    /// 英数字に隣り合う全角の記号・句読点を半角にしたもの (3。14 → 3.14、v1。2 → v1.2)。変わらなければ nil。
    static func halvedNearAlnum(_ s: String) -> String? {
        let chars = Array(s)
        func alnum(_ i: Int) -> Bool { i >= 0 && i < chars.count && chars[i].isASCII && (chars[i].isLetter || chars[i].isNumber) }
        var out = chars
        for (i, c) in chars.enumerated() where !c.isLetter && !c.isNumber && (alnum(i - 1) || alnum(i + 1)) {
            if let h = toHalf(c) { out[i] = h }
        }
        return out == chars ? nil : String(out)
    }

    /// 数字・記号だけからなる文字列の、全角 ⇄ 半角を入れ替えたもの。かな・漢字・英字を含むなら nil。
    static func toggled(_ s: String) -> String? {
        guard !s.isEmpty, !s.contains(where: { $0.isLetter && $0.isASCII }) else { return nil }
        if s.allSatisfy({ toFull($0) != nil }) { return String(s.compactMap(toFull)) }
        if s.allSatisfy({ toHalf($0) != nil }) {
            let half = String(s.compactMap(toHalf))
            return half.contains(where: { $0.isLetter }) ? nil : half
        }
        return nil
    }
}
