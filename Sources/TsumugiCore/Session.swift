import Foundation

public enum Key: Equatable {
    case char(Character)
    case space, shiftSpace, enter, backspace, escape, tab
    case left, right, up, down, shiftLeft, shiftRight
    case hiragana, katakana, latin
}

public struct Ghost: Equatable {
    public enum Source: Equatable { case history, neural }
    public var text: String
    public var reading: String
    public var source: Source

    public init(text: String, reading: String, source: Source) {
        self.text = text
        self.reading = reading
        self.source = source
    }
}

public struct SessionView: Equatable {
    public var segments: [String] = []
    public var focus: Int?
    public var candidates: [String] = []
    public var candidateIndex = 0
    public var ghost: Ghost?

    public init() {}

    public var markedText: String { segments.joined() }
    public var isComposing: Bool { !segments.isEmpty }
}

public final class Session {
    private enum Mode { case idle, composing, selecting }

    private let converter: Converter
    private let userModel: UserModel
    private let neural: NeuralAssist?

    public var onCommit: ((String) -> Void)?
    public var onAsyncUpdate: (() -> Void)?
    public var neuralDeadline: TimeInterval = 0.03
    public var predictionEnabled = true
    public var usesHabit = true
    public var contextProvider: (() -> String?)?
    public var autoSpacing = false
    public var tailProvider: (() -> String)?
    public var runsNeuralInline = false

    public var mixed: MixedSegmenter?
    private var mixedPlan: MixedPlan?
    private var pins: [Range<Int>] = []
    private var pinCycle: (starts: [Int], index: Int, end: Int)?

    private var mode = Mode.idle
    private var composer = Composer()
    private var live: [Segment] = []
    private var ghost: Ghost?
    private var ghostSuppressed = false

    private var held: [Segment] = []
    private var heldEdited = false
    private var heldBeforeSelecting: [Segment] = []
    private var heldInSelection = 0

    private var segments: [Segment] = []
    private var explicit: [Bool] = []
    private var focus = 0
    private var candidates: [Segment] = []
    private var wholeRawIndex: Int?
    private var latinOptions: [Int: (span: Range<Int>, pins: [Range<Int>])] = [:]
    private var candidateBase: (segments: [Segment], explicit: [Bool], focus: Int, pins: [Range<Int>])?
    private var pinsBeforeSelecting: [Range<Int>] = []
    private var autoLatin: [String] = []
    private var erasable: (words: [(lower: String, fromEnd: Int)], at: Double, deleted: Int)?
    static let latinEraseWindow = 5.0
    private var candidateIndex = 0

    private var leftContext = ""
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
                return shown.hasPrefix(" ") ? "␣" + shown.dropFirst() : shown
            }
            v.candidateIndex = candidateIndex
        }
        v.ghost = ghost
        return v
    }

    public var isComposing: Bool { mode != .idle }

    var specView: (mode: String, reading: String) {
        switch mode {
        case .idle: return ("idle", "")
        case .composing: return ("composing", (held + live).map(\.reading).joined() + (mixedPlan?.pending ?? composer.pending))
        case .selecting: return ("selecting", segments.map(\.reading).joined())
        }
    }
    private(set) var lastCommittedReading = ""

    var selectionSegments: [Segment] { segments }
    var ownSegmentStart: Int { heldInSelection }
    var rawKeys: String { composer.raw }
    var pinnedRanges: [Range<Int>] { pins }
    var latinCandidateSpans: [Int: Range<Int>] { latinOptions.mapValues(\.span) }

    func ownKeyRanges() -> [Range<Int>]? {
        Self.keyRanges(Array(segments.dropFirst(heldInSelection)), raw: Array(composer.raw))
    }

    private var tail: String { tailProvider?() ?? String(leftContext.suffix(2)) }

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

    public private(set) var directInput = false

    public func setDirectInput(_ on: Bool) {
        guard on != directInput else { return }
        directInput = on
        composer.direct = on
        if on { dismissGhost() }
        if mode == .composing { refreshComposition() }
    }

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
            transliterate(key)
        case .up:
            break
        }
        return true
    }

    private func pinTail() {
        guard let mixed else { return }
        let raw = composer.raw
        if var cycle = pinCycle, cycle.end == raw.count {
            pins.removeAll { $0.upperBound == cycle.end }
            cycle.index += 1
            guard cycle.index < cycle.starts.count else {
                pinCycle = nil
                transliterate(.latin)
                return
            }
            pinCycle = cycle
            pins.append(cycle.starts[cycle.index]..<cycle.end)
        } else {
            let fixed = pins.filter { $0.upperBound < raw.count }
            let starts = mixed.tailStarts(raw: raw, pins: fixed)
            guard let first = starts.first else {
                transliterate(.latin)
                return
            }
            pins = fixed + [first..<raw.count]
            pinCycle = (starts, 0, raw.count)
        }
        refreshComposition()
    }

    private static func isLatin(_ seg: Segment) -> Bool {
        !seg.reading.isEmpty && seg.reading.contains(where: \.isLetter)
            && seg.reading.allSatisfy { $0.isASCII && ($0.isLetter || $0 == "'" || $0 == "_" || ($0.isNumber && seg.reading.contains("_"))) }
    }

    private func learnLatin(_ committed: [Segment]) {
        guard let mixed, !userModel.isPaused else { return }
        var at = 0
        let raw = Array(composer.raw)
        for seg in committed where Self.isLatin(seg) && seg.surface.allSatisfy(\.isASCII) {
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

    private func commitReading(_ committed: [Segment]) -> String? {
        committed.contains(where: Self.isLatin) ? nil : composer.kana
    }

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
                    if focus < segments.count - 1 {
                        focus += 1
                        loadCandidates()
                    }
                }
            } else {
                holdSelection()
                return handleComposing(key)
            }
        }
        return true
    }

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
            } else {
                ghost = nil
            }
        } else if let g = ghost,
                  !g.reading.hasPrefix(reading) || !Romaji.isTyping(composer.pending, toward: String(g.reading.dropFirst(reading.count))) {
            ghost = nil
        }
        scheduleNeural(reading: reading)
    }

    private var hasTrailingLaugh: Bool {
        guard !directInput, (mixedPlan?.pending ?? composer.pending) == "w" else { return false }
        let raw = composer.raw
        if raw == "w" { return true }
        guard !raw.hasSuffix("ww"), let last = live.last?.reading.last, Spacing.isJapanese(last) else { return false }
        if let mixed {
            let lower = raw.lowercased()
            if mixed.lexicon.lookup(lower) != nil || (mixed.usesSystemWords && LatinLexicon.systemWords.contains(lower)) {
                return false
            }
        }
        return true
    }

    private func finalizeLive() {
        if hasTrailingLaugh {
            let unk = converter.dictionary.unknownId
            live.append(Segment(reading: "w", surface: "ｗ", lid: unk, rid: unk, cost: 0))
            return
        }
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
            if let refined = box.value { applyRefined(refined) }
        }
    }

    private func applyRefined(_ refined: [Segment]) {
        let text = refined.map(\.surface).joined()
        for seg in live where seg.learned && !text.contains(seg.surface) { return }
        live = refined
    }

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
        focus = min(heldInSelection, segments.count - 1)
        loadCandidates()
    }

    private func loadCandidates() {
        guard focus < segments.count else { return }
        let current = segments[focus]
        candidateBase = (segments, explicit, focus, pins)
        latinOptions = [:]
        if Self.isLatin(current) {
            let raw = current.reading
            var list = [current]
            let unk = converter.dictionary.unknownId
            var forms = [mixed?.form(raw.lowercased()) ?? raw, raw, raw.lowercased(), raw.prefix(1).uppercased() + raw.dropFirst().lowercased(), raw.uppercased()]
            if raw == "w" { forms.append("ｗ") }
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

    private func addLatinOptions() {
        guard let mixed, !directInput, focus >= heldInSelection, focus < segments.count else { return }
        let raw = Array(composer.raw)
        guard let ranges = Self.keyRanges(Array(segments.dropFirst(heldInSelection)), raw: raw) else { return }
        let k = focus - heldInSelection
        let r = ranges[k]
        func letters(_ x: Range<Int>) -> Bool { raw[x].allSatisfy { $0.isASCII && $0.isLetter } }
        guard !r.isEmpty, letters(r) else { return }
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
            let cover = min(r.lowerBound, span.lowerBound)..<max(r.upperBound, span.upperBound)
            let surface = zip(segs, newRanges).filter { $0.1.overlaps(cover) }.map(\.0.surface).joined()
            options.append((span, newPins, surface, mixed.cost(of: plan)))
        }
        guard let asTyped = options.first(where: { $0.span == r }) else { return }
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

    static let candidatesPerPage = 9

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
        if let base = candidateBase, segments.count != base.segments.count || pins != base.pins {
            segments = base.segments
            explicit = base.explicit
            focus = base.focus
            pins = base.pins
        }
        if let option = latinOptions[index] {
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
            segments[focus].unspaced = candidates[index].unspaced
        }
    }

    private func resizeLatin(_ delta: Int) {
        guard let mixed, !directInput, focus >= heldInSelection,
              let ranges = ownKeyRanges() else { return }
        let raw = Array(composer.raw)
        let current = ranges[focus - heldInSelection]
        let end = current.upperBound + delta
        guard end > current.lowerBound, end <= raw.count else { return }
        let span = current.lowerBound..<end
        guard raw[span].allSatisfy({ $0.isASCII && $0.isLetter }),
              segments[focus].reading.allSatisfy(\.isLetter) else { return }

        let word = String(raw[span])
        let tail = String(raw[end...])
        let remaining = pins.filter { $0.lowerBound >= end && !$0.overlaps(current) }
        let local = remaining.map { ($0.lowerBound - end)..<($0.upperBound - end) }
        let rest: [Segment]
        if tail.isEmpty {
            rest = []
        } else if let plan = mixed.plan(raw: tail, pins: local, final: true) {
            rest = segments(for: plan)
        } else {
            var suffix = Composer()
            for key in tail { suffix.input(key) }
            suffix.flush()
            rest = converter.convert(suffix.kana).first?.segments ?? []
        }
        guard tail.isEmpty || !rest.isEmpty else { return }
        pins = pins.filter { $0.upperBound <= span.lowerBound } + [span] + remaining
        pinCycle = nil
        segments[focus].reading = word
        segments[focus].surface = mixed.form(word)
        segments.replaceSubrange((focus + 1)..., with: rest)
        explicit.replaceSubrange(focus..., with: [true] + Array(repeating: false, count: rest.count))
        loadCandidates()
    }

    private func resizeFocused(_ delta: Int) {
        if Self.isLatin(segments[focus]) {
            resizeLatin(delta)
            return
        }
        guard !segments[focus...].contains(where: Self.isLatin) else { return }
        let reading = Array(segments[focus...].map(\.reading).joined())
        let newLength = segments[focus].reading.count + delta
        guard newLength >= 1, newLength <= reading.count else { return }
        let head = String(reading[..<newLength])
        let tail = String(reading[newLength...])
        guard let first = converter.segmentCandidates(head, limit: 1).first else { return }
        let rest = tail.isEmpty ? [] : (converter.convert(tail, leftRid: first.rid).first?.segments ?? [])
        segments = Array(segments[..<focus]) + [first] + rest
        explicit = Array(explicit[..<focus]) + [true] + Array(repeating: false, count: rest.count)
        loadCandidates()
    }

    private func transliterate(_ key: Key) {
        if mode == .composing { composer.flush() }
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

    private func learnSelection() {
        undoHastyChoices(segments)
        let now = userModel.now()
        learnLatin(Array(segments.dropFirst(heldInSelection)))
        heldInSelection = 0
        for (i, seg) in segments.enumerated() where explicit[i] {
            if Self.isLatin(seg) {
                if !seg.surface.allSatisfy(\.isASCII) { mixed?.lexicon.reject(seg.reading.lowercased()) }
                continue
            }
            let top = converter.segmentCandidates(seg.reading, limit: 12).map(\.cost).min() ?? seg.cost
            userModel.learnChoice(reading: seg.reading, surface: seg.surface, lid: seg.lid, rid: seg.rid, cost: seg.cost, topCost: top)
            recentChoices.append((seg.reading, seg.surface, now))
        }
        explicit = Array(repeating: false, count: segments.count)
    }

    public static let redoWindow: Double = 60
    private var recentChoices: [(reading: String, surface: String, time: Double)] = []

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

    private func commit(ghost g: Ghost) {
        let unk = converter.dictionary.unknownId
        commit([Segment(reading: g.reading, surface: g.text, lid: unk, rid: unk, cost: 0)], reading: g.reading)
    }

    private func commit(_ parts: [Segment], reading: String?) {
        let heldLatin = held.contains(where: Self.isLatin)
        let reading = heldEdited || heldLatin ? nil : reading.map { held.map(\.reading).joined() + $0 }
        let all = held + parts
        lastCommittedReading = all.map(\.reading).joined()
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

    private func syncContext(appending text: String) {
        if let doc = contextProvider?() {
            // 外部: 確定した文字列が入力先の文章に反映されるのが遅れるアプリがある
            leftContext = doc.hasSuffix(text) ? doc : doc + text
        } else {
            leftContext += text
        }
        leftContext = String(leftContext.suffix(Self.contextWindow))
    }

    private static let contextWindow = 300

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

    public func resetContext() {
        erasable = nil
        leftContext = ""
        leftReading = ""
        lastCommit = nil
        dismissGhost()
    }
}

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

enum Width {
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

    static func halvedNearAlnum(_ s: String) -> String? {
        let chars = Array(s)
        func alnum(_ i: Int) -> Bool { i >= 0 && i < chars.count && chars[i].isASCII && (chars[i].isLetter || chars[i].isNumber) }
        var out = chars
        for (i, c) in chars.enumerated() where !c.isLetter && !c.isNumber && (alnum(i - 1) || alnum(i + 1)) {
            if let h = toHalf(c) { out[i] = h }
        }
        return out == chars ? nil : String(out)
    }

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
