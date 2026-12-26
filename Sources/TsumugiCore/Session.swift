import Foundation
import os

public enum Key: Equatable {
    case char(Character)
    case space, shiftSpace, enter, backspace, escape, tab
    case left, right, up, down, shiftLeft, shiftRight
    case hiragana, katakana, latin
}

public struct Ghost: Equatable {
    public enum Source: Equatable { case neural }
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
    public var observation: InputObservation?

    public func displayed(_ ghost: Ghost) {
        observation?.show(ghost, prefix: composer.kana.count)
    }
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
    private var pinCycle: (starts: ArraySlice<Int>, end: Int)?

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
    private var explicit = Set<Int>()
    private var focus = 0
    private var candidates: [Segment] = []
    private var wholeRawIndex: Int?
    private var latinOptions: [Int: (span: Range<Int>, pins: [Range<Int>])] = [:]
    private var candidateBase: (segments: [Segment], explicit: Set<Int>, focus: Int, pins: [Range<Int>])?
    private var pinsBeforeSelecting: [Range<Int>] = []
    private var autoLatin: [String] = []
    private var erasable: (words: [(lower: String, fromEnd: Int)], at: Double, deleted: Int)?
    static let latinEraseWindow = 5.0
    private var candidateIndex = 0

    private var leftContext = ""
    private var leftReading = ""
    private var lastCommit: Double?

    private let queue = DispatchQueue(label: "tsumugi.neural", qos: .userInitiated)
    private let generation = OSAllocatedUnfairLock(initialState: 0)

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
        let raw = composer.raw
        let plan = directInput ? nil : mixed?.plan(raw: raw, pins: pins, final: true)
        return Self.keyRanges(Array(segments.dropFirst(heldInSelection)), raw: raw, plan: plan)
    }

    private var tail: String { tailProvider?() ?? String(leftContext.suffix(2)) }

    func spaced(_ segs: [Segment]) -> [String] {
        guard autoSpacing else { return segs.map(\.surface) }
        var writer = Spacing.Writer()
        var out = segs.map { writer.append($0.surface, unspaced: $0.unspaced) }
        if let i = out.firstIndex(where: { !$0.isEmpty }), !segs[i].unspaced,
           Spacing.needsSpace(after: tail, before: out[i], betweenWords: true) {
            out[i] = " " + out[i]
        }
        return out
    }

    public var directInput: Bool { composer.direct }

    public func setDirectInput(_ on: Bool) {
        guard on != directInput else { return }
        composer.direct = on
        if on { dismissGhost() }
        if mode == .composing { refreshComposition() }
    }

    @discardableResult
    public func handle(_ key: Key) -> Bool {
        let tracking = directInput ? nil : observation
        let composing = isComposing
        tracking?.begin(key)
        defer {
            if let tracking {
                if case .char = key, mode == .composing {
                    tracking.progress(composer.kana, pending: composer.pending, visible: ghost)
                } else if ghost == nil {
                    tracking.end(.expired)
                }
                tracking.finishKey(cancelled: composing && !isComposing && (key == .escape || key == .backspace))
            }
        }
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
            refreshComposition(afterDeletion: true)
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
        case .space, .shiftSpace, .down, .left, .right, .shiftLeft, .shiftRight:
            finalizeLive()
            enterSelecting(live)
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
        let end = raw.count
        let fixed = pins.filter { $0.upperBound < end }
        var starts: ArraySlice<Int>
        if let cycle = pinCycle, cycle.end == end {
            starts = cycle.starts
        } else {
            starts = mixed.tailStarts(raw: raw, pins: fixed)[...]
        }
        guard let start = starts.popFirst() else {
            if pinCycle != nil { pins = fixed }
            pinCycle = nil
            transliterate(.latin)
            return
        }
        pins = fixed + [start..<end]
        pinCycle = (starts, end)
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
            let range = raw[at...].firstRange(of: seg.reading)
            let pinned = range.map(pins.contains) ?? false
            if let range { at = range.upperBound }
            let explicit = pinned || seg.reading.contains(where: \.isUppercase)
            if explicit {
                mixed.lexicon.learn(seg.surface, weight: 2)
            } else if mixed.lexicon.lookup(seg.reading.lowercased()) != nil {
                autoLatin.append(seg.surface.lowercased())
            }
        }
    }

    private func commitReading(_ committed: [Segment]) -> String? {
        committed.contains(where: Self.isLatin) ? nil : composer.kana
    }

    private func segments(for plan: MixedPlan) -> [Segment] {
        plan.pieces.flatMap { $0.segments(using: converter) }
    }

    private func handleSelecting(_ key: Key) -> Bool {
        switch key {
        case .space, .down, .tab:
            moveCandidate(1)
        case .shiftSpace, .up:
            moveCandidate(-1)
        case .left, .right:
            focus = (focus + (key == .left ? segments.count - 1 : 1)) % segments.count
            loadCandidates()
        case .shiftLeft, .shiftRight:
            let old = segments.map(\.reading)
            resizeFocused(key == .shiftLeft ? -1 : 1)
            if old != segments.map(\.reading) { observation?.action("resize") }
        case .enter:
            commitSelection()
        case .escape, .backspace:
            mode = .composing
            observation?.back()
            held = heldBeforeSelecting
            pins = pinsBeforeSelecting
            pinCycle = nil
            refreshComposition()
        case .hiragana, .katakana, .latin:
            transliterate(key)
        case .char(let c):
            guard let d = c.wholeNumberValue, c.isASCII, (1...Self.candidatesPerPage).contains(d) else {
                holdSelection()
                return handleComposing(key)
            }
            let index = candidateIndex - candidateIndex % Self.candidatesPerPage + d - 1
            guard candidates.indices.contains(index) else { return true }
            select(index)
            if focus < segments.count - 1 {
                focus += 1
                loadCandidates()
            }
        }
        return true
    }

    private func refreshComposition(afterDeletion: Bool = false) {
        if composer.isEmpty {
            mode = held.isEmpty ? .idle : .composing
            live = []
            mixedPlan = nil
            ghost = nil
            bumpGeneration()
            return
        }
        mixedPlan = directInput ? nil : mixed?.plan(raw: composer.raw, pins: pins)
        let reading = composer.kana
        live = mixedPlan.map(segments(for:)) ?? converter.convert(reading).first?.segments ?? []
        if afterDeletion, !directInput, let last = live.last, last.reading.last?.isKana == true {
            bumpGeneration()
            ghost = nil
            live[live.count - 1].surface = last.reading
            return
        }
        if let plan = mixedPlan {
            ghost = nil
            scheduleNeural(reading: "", plan: plan)
            return
        }
        if ghostSuppressed || !predictionEnabled || directInput {
            ghost = nil
        } else if composer.pending.isEmpty {
            if let g = ghost, !g.reading.hasPrefix(reading) || g.reading.count <= reading.count { ghost = nil }
        } else if let g = ghost,
                  !g.reading.hasPrefix(reading) || !Romaji.isTyping(composer.pending, toward: String(g.reading.dropFirst(reading.count))) {
            ghost = nil
        }
        scheduleNeural(reading: reading)
    }

    private func finalizeLive() {
        if !directInput, let plan = MixedPlan.finishing(composer, current: mixedPlan, mixed: mixed, pins: pins) {
            if let suffix = plan.pieces.last, suffix.role == .literal {
                live += suffix.segments(using: converter)
                return
            }
            if plan != mixedPlan {
                mixedPlan = plan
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
        generation.withLock {
            $0 += 1
            return $0
        }
    }

    private func isCurrent(_ gen: Int) -> Bool {
        generation.withLock { $0 == gen }
    }

    private func prediction(_ neural: NeuralAssist, prefix: String, context: String, gen: Int) -> () -> Ghost? {
        let habit = habitHint()
        return { [weak self, converter] in
            let cancelled = { !(self?.isCurrent(gen) ?? false) }
            guard !cancelled(),
                  let p = neural.predict(readingPrefix: prefix, leftContext: context, habit: habit, isCancelled: cancelled),
                  prefix.isEmpty ? (p.reading.count >= 3 && p.confidence >= 0.45) : p.reading.count >= prefix.count + 2
            else { return nil }
            if let out = neural.convert(reading: p.reading, leftContext: context, isCancelled: cancelled),
               converter.cheapestConversion(of: p.reading, producing: out) != nil {
                return Ghost(text: out, reading: p.reading, source: .neural)
            }
            return converter.convert(p.reading).first.map { Ghost(text: $0.text, reading: p.reading, source: .neural) }
        }
    }

    private func scheduleNeural(reading: String, predict: Bool = true, plan: MixedPlan? = nil) {
        if let observation, !directInput {
            observation.context(spaced(held + live).joined(), length: composer.raw.count)
        }
        let gen = bumpGeneration()
        guard let neural, !reading.isEmpty || plan != nil else { return }
        let context = String((leftContext + held.map(\.surface).joined()).suffix(Self.contextWindow))
        let wantsPrediction = plan == nil && predict && predictionEnabled && !directInput && ghost == nil && !ghostSuppressed && composer.pending.isEmpty
        let converter = self.converter
        let cancelled = { [weak self] in !(self?.isCurrent(gen) ?? false) }

        let refine: () -> [Segment]? = {
            func convert(_ kana: String, after left: String) -> [Segment]? {
                guard kana.count >= 2, !cancelled(),
                      let out = neural.convert(reading: kana, leftContext: left, isCancelled: cancelled) else { return nil }
                return converter.cheapestConversion(of: kana, producing: out)?.segments
            }
            guard let plan else { return convert(reading, after: context) }
            var out: [Segment] = []
            var left = context
            var improved = false
            for piece in plan.pieces {
                if cancelled() { return nil }
                let refined = piece.role == .kana ? convert(piece.text, after: left) : nil
                let segs = refined ?? piece.segments(using: converter)
                if refined != nil { improved = true }
                out += segs
                left = Spacing.spaced(left + segs.map(\.surface).joined())
            }
            return improved ? out : nil
        }
        let predictGhost = wantsPrediction ? prediction(neural, prefix: reading, context: context, gen: gen) : nil
        if runsNeuralInline {
            if let r = refine() { applyRefined(r) }
            if let g = predictGhost?() { ghost = g }
            return
        }

        let measure = observation != nil && !directInput && (plan?.pieces.contains { $0.role == .kana && $0.text.count >= 2 } ?? (reading.count >= 2))
            ? observation?.neural() : nil
        let start = InputObservation.now
        let result = OSAllocatedUnfairLock(initialState: (waiting: true, completed: false, segments: [Segment]?.none, run: 0.0, wait: 0.0))
        let done = DispatchSemaphore(value: 0)
        queue.async { [weak self] in
            let began = measure == nil ? 0 : InputObservation.now
            let refined = refine()
            let run = measure == nil ? 0 : InputObservation.now - began
            let state = result.withLock {
                $0.completed = true
                $0.segments = refined
                $0.run = run
                return $0
            }
            done.signal()
            if !state.waiting, refined != nil || measure != nil {
                DispatchQueue.main.async {
                    guard let self, self.isCurrent(gen), self.mode == .composing else {
                        measure?("discarded", state.wait, run, true)
                        return
                    }
                    guard let refined else { measure?("empty", state.wait, run, true); return }
                    let applied = self.applyRefined(refined)
                    measure?(applied ? "late" : "protected", state.wait, run, true)
                    self.onAsyncUpdate?()
                }
            }
            if let g = predictGhost?() {
                DispatchQueue.main.async {
                    guard let self, self.isCurrent(gen), self.mode == .composing else { return }
                    self.ghost = g
                    self.onAsyncUpdate?()
                }
            }
        }
        let timeout = done.wait(timeout: .now() + neuralDeadline) == .timedOut
        let ready = result.withLock {
            $0.waiting = false
            $0.wait = InputObservation.now - start
            return $0
        }
        if let segments = ready.segments {
            let applied = applyRefined(segments)
            measure?(applied ? (timeout ? "late" : "onTime") : "protected", ready.wait, ready.run, timeout)
        } else if ready.completed {
            measure?("empty", ready.wait, ready.run, timeout)
        }
    }

    @discardableResult
    private func applyRefined(_ refined: [Segment]) -> Bool {
        let text = refined.map(\.surface).joined()
        for seg in live where seg.learned && !text.contains(seg.surface) { return false }
        live = refined
        return true
    }

    private func enterSelecting(_ parts: [Segment], chosen: Bool = false) {
        bumpGeneration()
        ghost = nil
        observation?.selecting(spaced(held + live).joined())
        mode = .selecting
        heldBeforeSelecting = held
        pinsBeforeSelecting = pins
        heldInSelection = held.count
        segments = held + parts
        held = []
        explicit = []
        focus = min(heldInSelection, segments.count - 1)
        if chosen { explicit.insert(focus) }
        loadCandidates()
    }

    private func loadCandidates() {
        guard focus < segments.count else { return }
        let current = segments[focus]
        candidateBase = (segments, explicit, focus, pins)
        latinOptions = [:]
        let latin = Self.isLatin(current)
        if latin {
            candidates = MixedPiece.latinCandidates(for: current, mixed: mixed, converter: converter)
        } else {
            candidates = [current] + converter.segmentCandidates(current.reading).filter { $0.surface != current.surface }
            if let other = Width.toggled(current.surface) ?? Width.halvedNearAlnum(current.surface) {
                candidates.removeAll { $0.surface == other }
                candidates.insert(Segment(reading: current.reading, surface: other, lid: current.lid, rid: current.rid, cost: current.cost), at: 1)
            }
        }
        candidateIndex = 0
        addSpacingVariant()
        if !latin { addLatinOptions() }
        addWholeRaw()
    }

    private func addLatinOptions() {
        guard let mixed, !directInput, focus >= heldInSelection, focus < segments.count else { return }
        let raw = Array(composer.raw)
        guard let ranges = ownKeyRanges() else { return }
        let k = focus - heldInSelection
        let r = ranges[k]
        func letters(_ x: Range<Int>) -> Bool { raw[x].allSatisfy { $0.isASCII && $0.isLetter } }
        guard !r.isEmpty, letters(r) else { return }
        let end = raw[r.upperBound...].prefix(LatinLexicon.maxLength).prefix(while: Spacing.isLatin).endIndex
        var spans = [r]
        for lo in r {
            for hi in stride(from: lo + 2, through: min(end, lo + LatinLexicon.maxLength), by: 1) {
                let span = lo..<hi
                if span != r, mixed.isWordLike(String(raw[span]).lowercased()) { spans.append(span) }
            }
        }
        let rawText = String(raw)
        var options: [(span: Range<Int>, pins: [Range<Int>], surface: String, cost: Double)] = []
        for span in spans {
            let newPins = pins.filter { !$0.overlaps(span) } + [span]
            guard let plan = mixed.plan(raw: rawText, pins: newPins, final: true) else { continue }
            let segs = segments(for: plan)
            guard let newRanges = Self.keyRanges(segs, raw: rawText, plan: plan) else { continue }
            let cover = r.lowerBound..<max(r.upperBound, span.upperBound)
            let surface = zip(segs, newRanges).filter { $0.1.overlaps(cover) }.map(\.0.surface).joined()
            options.append((span, newPins, surface, mixed.cost(of: plan)))
        }
        guard let asTyped = options.first(where: { $0.span == r }) else { return }
        let words = options.filter { $0.span != r }.sorted { $0.cost < $1.cost }.prefix(2)
        let unk = converter.dictionary.unknownId
        var ordered = [asTyped] + words
        if let i = ordered.firstIndex(where: { $0.span.lowerBound == r.lowerBound && $0.span.upperBound > r.upperBound }),
           !mixed.isWordLike(String(raw[r]).lowercased()) {
            ordered.swapAt(0, i)
        }
        for (rank, o) in ordered.enumerated() where !candidates.contains(where: { $0.surface == o.surface }) {
            let at = rank == 0 ? min(Self.candidatesPerPage - 1, candidates.count) : candidates.count
            let segment = Segment(reading: segments[focus].reading, surface: o.surface, lid: unk, rid: unk, cost: 6000)
            candidates.insert(segment, at: at)
            latinOptions[at] = (o.span, o.pins)
        }
    }

    static let candidatesPerPage = 9

    private static func keyRanges(_ segs: [Segment], raw: String, plan: MixedPlan?) -> [Range<Int>]? {
        let units = plan?.pieces.flatMap { piece -> [Composer.Unit] in
            if piece.role == .kana { return Composer(piece.raw, final: true).units }
            return [Composer.Unit(kana: piece.raw, raw: piece.raw)]
        } ?? Composer(raw, final: true).units
        guard units.map(\.raw).joined() == raw, units.map(\.display).joined() == segs.map(\.reading).joined() else { return nil }
        var rest = units[...]
        var at = 0, remaining = 0
        return segs.map { segment in
            let start = at
            remaining += segment.reading.count
            while remaining > 0, let unit = rest.popFirst() {
                remaining -= unit.display.count
                at += unit.raw.count
            }
            return start..<at
        }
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
        observation?.action("choice")
        if latinOptions[index] != nil || index == wholeRawIndex { observation?.action("latin") }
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
            explicit = explicit.filter { $0 < heldInSelection }
            let ranges = Self.keyRanges(segs, raw: composer.raw, plan: plan) ?? []
            focus = heldInSelection + (ranges.firstIndex { $0.contains(option.span.lowerBound) } ?? 0)
            return
        }
        if index == wholeRawIndex {
            segments = Array(segments[..<focus]) + [candidates[index]]
            explicit = explicit.filter { $0 < focus }
            loadCandidates()
            return
        }
        candidateIndex = index
        if segments[focus].surface != candidates[index].surface {
            segments[focus] = candidates[index]
            explicit.insert(focus)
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
        let rest = mixed.plan(raw: tail, pins: local, final: true).map(segments(for:))
            ?? converter.convert(Composer(tail, final: true).kana).first?.segments ?? []
        guard tail.isEmpty || !rest.isEmpty else { return }
        pins = pins.filter { $0.upperBound <= span.lowerBound } + [span] + remaining
        pinCycle = nil
        var first = segments[focus]
        first.reading = word
        first.surface = mixed.form(word)
        replaceFocused(first, rest: rest)
    }

    private func replaceFocused(_ first: Segment, rest: [Segment]) {
        segments.replaceSubrange(focus..., with: [first] + rest)
        explicit = explicit.filter { $0 < focus }
        explicit.insert(focus)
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
        let rest = converter.convert(tail, leftRid: first.rid).first?.segments ?? []
        replaceFocused(first, rest: rest)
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
        if mode == .composing {
            enterSelecting([converted], chosen: key != .latin)
        } else {
            segments = [converted]
            focus = 0
            explicit = key == .latin ? [] : [0]
            loadCandidates()
        }
    }

    private func commitSelection() {
        learnSelection()
        let latin = segments.contains(where: Self.isLatin)
        commit(segments, reading: latin || heldEdited ? nil : segments.map(\.reading).joined())
    }

    private func holdSelection() {
        learnSelection()
        observation?.held(spaced(segments).joined())
        held = segments
        clearComposition()
        mode = .composing
    }

    private func clearComposition() {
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
    }

    private func learnSelection() {
        undoHastyChoices(segments)
        let now = userModel.now()
        learnLatin(Array(segments.dropFirst(heldInSelection)))
        heldInSelection = 0
        for (i, seg) in segments.enumerated() where explicit.contains(i) {
            if Self.isLatin(seg) {
                if !seg.surface.allSatisfy(\.isASCII) { mixed?.lexicon.reject(seg.reading.lowercased()) }
                continue
            }
            let top = converter.segmentCandidates(seg.reading, limit: 12).map(\.cost).min() ?? seg.cost
            userModel.learnChoice(reading: seg.reading, surface: seg.surface, lid: seg.lid, rid: seg.rid, cost: seg.cost, firstCandidateCost: top)
            recentChoices.append((seg.reading, seg.surface, now))
        }
        explicit = []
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
        observation?.accept(prefix: composer.kana.count)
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
        if !directInput && !text.isEmpty {
            observation?.end(.expired)
            observation?.commit(shown, length: lastCommittedReading.count)
        }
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
        clearComposition()
        mode = .idle
        guard !text.isEmpty else { return }
        onCommit?(shown)
        let now = userModel.now()
        if let reading {
            userModel.recordReading(reading, continuesPreviousCommit: lastCommit.map { now - $0 < 30 } ?? false)
            leftReading = String((leftReading + reading).suffix(UserModel.maxHabitOrder))
        } else {
            leftReading = ""
        }
        lastCommit = now
        syncContext(appending: shown)

        guard predictionEnabled, let neural else { return }
        let work = prediction(neural, prefix: "", context: leftContext, gen: gen)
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
        func alnum(_ i: Int) -> Bool { chars.indices.contains(i) && Spacing.isAlnum(chars[i]) }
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
