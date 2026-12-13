import Foundation

public final class LatinLexicon {
    struct Entry: Codable {
        var forms: [String: Int] = [:]
        var rejected = 0
        var count: Int { forms.values.reduce(0, +) }
    }

    private var words: [String: Entry] = [:]
    private let fileURL: URL?
    private let lock = NSLock()
    private var saveScheduled = false

    public static func defaultURL() -> URL {
        UserModel.defaultURL().deletingLastPathComponent().appendingPathComponent("latin_words.json")
    }

    public init(fileURL: URL?) {
        self.fileURL = fileURL
        if let fileURL, let data = try? Data(contentsOf: fileURL),
           let loaded = try? JSONDecoder().decode([String: Entry].self, from: data) {
            words = loaded
        }
    }

    public var count: Int { lock.withLock { words.count } }

    public func lookup(_ lower: String) -> (form: String, count: Int)? {
        lock.lock(); defer { lock.unlock() }
        guard let e = words[lower] else { return nil }
        let n = e.count - e.rejected * 2
        guard n >= 2, let form = e.forms.max(by: { ($0.value, $1.key) < ($1.value, $0.key) })?.key else { return nil }
        return (form, n)
    }

    public func learn(_ surface: String, weight: Int = 1) {
        let lower = surface.lowercased()
        guard lower.count >= 2, lower.count <= 30, lower.allSatisfy({ $0.isASCII && ($0.isLetter || $0 == "-" || $0 == "'") }) else { return }
        lock.withLock { words[lower, default: Entry()].forms[surface, default: 0] += weight }
        scheduleSave()
    }

    fileprivate func wasRejected(_ lower: String) -> Bool {
        lock.withLock { (words[lower]?.rejected ?? 0) > 0 }
    }

    public func reject(_ lower: String) {
        lock.withLock { words[lower]?.rejected += 1 }
        scheduleSave()
    }

    public func forgetAll() {
        lock.withLock { words.removeAll() }
        save()
    }

    private func scheduleSave() {
        guard fileURL != nil else { return }
        lock.lock()
        let already = saveScheduled
        saveScheduled = true
        lock.unlock()
        guard !already else { return }
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 2) { [weak self] in self?.save() }
    }

    public func save() {
        guard let fileURL else { return }
        lock.lock()
        saveScheduled = false
        let snapshot = words
        lock.unlock()
        if let data = try? JSONEncoder().encode(snapshot) { try? data.write(to: fileURL, options: .atomic) }
    }

    public static let systemWords: Set<String> = {
        guard let text = try? String(contentsOfFile: "/usr/share/dict/words", encoding: .utf8) else { return [] }
        return Set(text.split(separator: "\n").map { $0.lowercased() })
    }()
}

public struct MixedPiece: Equatable {
    public enum Role { case kana, latin, literal }

    public let role: Role
    public var raw: String
    public var text: String
    public var isEnglish: Bool { role == .latin }

    func segments(using converter: Converter) -> [Segment] {
        if role == .kana { return converter.convert(text).first?.segments ?? [] }
        let unk = converter.dictionary.unknownId
        return [Segment(reading: raw, surface: text, lid: unk, rid: unk, cost: role == .literal ? 0 : 3000)]
    }

    static func latinCandidates(for current: Segment, mixed: MixedSegmenter?, converter: Converter) -> [Segment] {
        let raw = current.reading
        let lower = raw.lowercased()
        var forms = [mixed?.form(lower) ?? raw, raw, lower, raw.prefix(1).uppercased() + lower.dropFirst(), raw.uppercased()]
        if let literal = terminalForms[raw] { forms.append(literal) }
        let kana = Composer(lower, final: true).kana
        if !kana.contains(where: \.isASCII) {
            forms += converter.convert(kana).prefix(1).map(\.text) + [kana, kana.katakana]
        }
        var list = [current]
        for form in forms where !list.contains(where: { $0.surface == form }) {
            let role: Role = form == terminalForms[raw] ? .literal : .latin
            list += MixedPiece(role: role, raw: raw, text: form).segments(using: converter)
        }
        return list
    }

    static let terminalForms = ["w": "ｗ"]
}

public struct MixedPlan: Equatable {
    public var pieces: [MixedPiece]
    public var pending: String
    public var hasEnglish: Bool { pieces.contains(where: \.isEnglish) }

    static func finishing(_ composer: Composer, current: MixedPlan?, mixed: MixedSegmenter?, pins: [Range<Int>]) -> MixedPlan? {
        let raw = composer.raw
        let pending = current?.pending ?? composer.pending
        if let text = MixedPiece.terminalForms[pending],
           !raw.dropLast(pending.count).hasSuffix(pending),
           mixed?.isDictionaryWord(raw.lowercased()) != true,
           !pins.contains(where: { $0.upperBound == raw.count }) {
            var prefix = current?.pieces ?? []
            if current == nil, !composer.kana.isEmpty {
                prefix.append(MixedPiece(role: .kana, raw: String(raw.dropLast(pending.count)), text: composer.kana))
            }
            if raw == pending || prefix.last?.text.last.map(Spacing.isJapanese) == true {
                prefix.append(MixedPiece(role: .literal, raw: pending, text: text))
                return MixedPlan(pieces: prefix, pending: "")
            }
        }
        return mixed?.split(raw: raw, pins: pins, final: true)
    }
}

public final class MixedSegmenter {
    private let converter: Converter
    public let lexicon: LatinLexicon
    public var usesSystemWords = true

    // 根拠: 費用の値は、自分の過去の入力の英字まじりの句 522 個で合わせた (docs/DESIGN.md の計測)
    var userBase = 3500.0, userLog = 300.0, userFloor = 1500.0
    var systemCost = 7000.0, unknownBase = 3000.0, unknownPer = 1500.0
    var shortPenalty = 2500.0, switchCost = 1000.0, capitalBase = 1500.0
    var ambiguousPenalty = 2500.0
    var tailPenalty = 3000.0
    let pendingOnlyKanaCost = 300.0

    private var conversions: [String: Conversion?] = [:]
    private var parses: [String: (kana: String, pending: String)?] = [:]

    public init(converter: Converter, lexicon: LatinLexicon) {
        self.converter = converter
        self.lexicon = lexicon
    }

    public func setCost(_ name: String, _ value: Double) {
        switch name {
        case "user": userBase = value
        case "system": systemCost = value
        case "unknown": unknownBase = value
        case "unknownPer": unknownPer = value
        case "short": shortPenalty = value
        case "switch": switchCost = value
        case "capital": capitalBase = value
        case "ambiguous": ambiguousPenalty = value
        case "tail": tailPenalty = value
        default: break
        }
    }

    private func parse(_ raw: String, allowPending: Bool) -> (kana: String, pending: String)? {
        let key = (allowPending ? "p" : "f") + raw
        if let hit = parses[key] { return hit }
        var result: (kana: String, pending: String)?
        if !raw.contains(where: \.isUppercase) {
            let c = Composer(raw, final: !allowPending)
            let kana = c.kana
            if !kana.contains(where: \.isASCII), !(kana.isEmpty && c.pending.isEmpty) { result = (kana, c.pending) }
        }
        if parses.count > 20000 { parses.removeAll() }
        parses[key] = result
        return result
    }

    private func conversion(_ kana: String) -> Conversion? {
        if let hit = conversions[kana] { return hit }
        let c = converter.convert(kana).first
        if conversions.count > 5000 { conversions.removeAll() }
        conversions[kana] = c
        return c
    }

    private static let suffixes = ["ing", "ed", "es", "er", "ly", "s", "d"]

    private func inSystem(_ w: String) -> Bool {
        guard usesSystemWords, w.count >= 4 else { return false }
        let words = LatinLexicon.systemWords
        if words.contains(w) { return true }
        for suffix in Self.suffixes where w.hasSuffix(suffix) && w.count - suffix.count >= 3 {
            let stem = String(w.dropLast(suffix.count))
            if words.contains(stem) || words.contains(stem + "e") || lexicon.lookup(stem) != nil { return true }
            if stem.count >= 4, stem.last == stem.dropLast().last, words.contains(String(stem.dropLast())) { return true }
        }
        return false
    }

    private func wordCost(_ w: String, interior: Bool = false) -> Double? {
        var cost: Double
        let kanaLimit: Double
        if let e = lexicon.lookup(w), w.count >= 3 || e.count >= 3 {
            cost = max(userFloor, userBase - userLog * log(Double(e.count))) + (w.count <= 2 ? shortPenalty : 0)
            kanaLimit = 6000
        } else if inSystem(w) {
            cost = systemCost
            kanaLimit = interior || lexicon.wasRejected(w) ? systemCost + switchCost + ambiguousPenalty : 6000
        } else {
            return nil
        }
        if let p = parse(w, allowPending: false), let c = conversion(p.kana), c.segments.count == 1, Double(c.cost) < kanaLimit {
            cost += ambiguousPenalty
        }
        return switchCost + cost
    }

    public func form(_ raw: String) -> String {
        if raw.contains(where: \.isUppercase) { return raw }
        return lexicon.lookup(raw)?.form ?? raw
    }

    fileprivate func isDictionaryWord(_ word: String) -> Bool {
        word.count >= 2 && (lexicon.lookup(word) != nil || (usesSystemWords && LatinLexicon.systemWords.contains(word)))
    }

    public func plan(raw: String, pins: [Range<Int>] = [], final: Bool = false) -> MixedPlan? {
        if final, MixedPiece.terminalForms.keys.contains(where: { raw.hasSuffix($0) }) {
            let composer = Composer(raw, final: false)
            let current = split(raw: raw, pins: pins, final: false)
            return MixedPlan.finishing(composer, current: current, mixed: self, pins: pins)
        }
        return split(raw: raw, pins: pins, final: final)
    }

    fileprivate func split(raw: String, pins: [Range<Int>], final: Bool) -> MixedPlan? {
        let chars = Array(raw)
        guard !chars.isEmpty, chars.count <= 160 else { return nil }
        func isWordChar(_ c: Character) -> Bool { c.isASCII && c.isLetter || c == "-" }
        var pieces: [MixedPiece] = []
        var pending = ""
        var i = 0
        var ident: Range<Int>?
        while i < chars.count {
            if ident == nil || ident!.upperBound <= i, let span = identifierSpan(chars, from: i, final: final) { ident = span }
            if let span = ident, span.lowerBound == i {
                let part = String(chars[span])
                pieces.append(MixedPiece(role: .latin, raw: part, text: part))
                i = span.upperBound
                continue
            }
            var j = i
            let word = isWordChar(chars[i])
            while j < chars.count, isWordChar(chars[j]) == word, ident.map({ j < $0.lowerBound || j >= $0.upperBound }) ?? true { j += 1 }
            if j == i { j += 1 }
            let part = String(chars[i..<j])
            let last = j == chars.count
            if word {
                let local = pins.compactMap { p -> Range<Int>? in
                    p.lowerBound >= i && p.upperBound <= j ? (p.lowerBound - i)..<(p.upperBound - i) : nil
                }
                let beforeNumber = !last && Spacing.isDigit(chars[j])
                if let solved = solve(part, pins: local, allowPending: last && !final, beforeNumber: beforeNumber) {
                    pieces += solved.pieces
                    pending = solved.pending
                    i = j
                    continue
                }
            }
            let c = Composer(part, final: !last || final)
            if last { pending = c.pending }
            pieces.append(MixedPiece(role: .kana, raw: part, text: c.kana))
            i = j
        }
        var merged: [MixedPiece] = []
        for p in pieces where !p.raw.isEmpty {
            if let lastPiece = merged.last, lastPiece.role == p.role {
                merged[merged.count - 1].raw += p.raw
                merged[merged.count - 1].text = p.isEnglish ? form(merged[merged.count - 1].raw) : lastPiece.text + p.text
            } else {
                merged.append(p)
            }
        }
        if !pending.isEmpty, merged.last?.role == .kana {
            merged[merged.count - 1].raw.removeLast(pending.count)
        }
        let plan = MixedPlan(pieces: merged.filter { !$0.text.isEmpty }, pending: pending)
        return plan.hasEnglish ? plan : nil
    }

    private func latinCosts(_ r: [Character], lower: [Character], pins: [Range<Int>],
                            allowPending: Bool, beforeNumber: Bool) -> [Range<Int>: Double] {
        let n = r.count
        var eng: [Range<Int>: Double] = [:]
        func add(_ s: Range<Int>, _ c: Double) { if c < eng[s] ?? .infinity { eng[s] = c } }
        for i in 0..<n {
            for j in (i + 2)...max(i + 2, min(n, i + 20)) where j <= n {
                if let c = wordCost(String(lower[i..<j]), interior: i > 0 && j < n) {
                    add(i..<j, c)
                }
            }
        }
        for i in 0..<n where r[i].isUppercase && (i == 0 || !r[i - 1].isUppercase) {
            if beforeNumber, i + 1 < n, r[i...].allSatisfy(\.isLetter) {
                for start in max(0, i - 20)..<i {
                    let prefix = String(r[start..<i])
                    guard prefix.allSatisfy(\.isLowercase),
                          start == 0 || parse(String(r[..<start]), allowPending: true)?.pending.isEmpty == true,
                          prefix.count == 1 || lexicon.lookup(prefix) != nil ||
                            (isDictionaryWord(prefix) && parse(prefix, allowPending: false) == nil) else { continue }
                    add(start..<n, switchCost + capitalBase)
                }
            }
            let acronym = i + 1 < n && r[i + 1].isUppercase
            var knownEnd = i
            for j in (i + 1)...min(n, i + 20) {
                let span = i..<j
                if acronym {
                    let extra = eng[span] == nil ? unknownPer * Double(j - i) : 0
                    add(span, switchCost + capitalBase + extra)
                    continue
                }
                let prefix = String(lower[i..<j])
                if lexicon.lookup(prefix) != nil || (usesSystemWords && j - i >= 3 && LatinLexicon.systemWords.contains(prefix)) {
                    knownEnd = j
                }
                let suffixStart = (i..<j).first { start in
                    start > i && j - start >= 4 && eng[start..<j] != nil
                } ?? j
                let unknown = min(j - knownEnd, suffixStart - i)
                let partial = unknown > 0 && unknown < j - i
                let extra = max(partial ? unknownBase : 0, unknownPer * Double(unknown))
                add(span, switchCost + capitalBase + extra)
            }
        }
        var c = Composer()
        var bad: [Int] = []
        for (i, ch) in lower.enumerated() {
            c.input(ch)
            if c.kana.contains(where: \.isASCII) { bad.append(i); c = Composer() }
        }
        if !allowPending, !c.pending.isEmpty, c.pending != "n" { bad.append(n - 1) }
        for b in Set(bad.flatMap { [$0, max(0, $0 - 1)] }) {
            for i in max(0, b - 14)...b {
                for j in (b + 1)...min(n, b + 14) where j - i >= 2 && j - i <= 20 {
                    add(i..<j, switchCost + unknownBase + unknownPer * Double(j - i))
                }
            }
        }
        if allowPending {
            var tails: Set<Int> = [n]
            for t in max(0, n - 3)..<n {
                if let p = parse(String(lower[t..<n]), allowPending: true), p.kana.isEmpty { tails.insert(t) }
            }
            for (s, cost) in eng where tails.contains(s.upperBound) && parse(String(lower[s.lowerBound..<n]), allowPending: true) != nil {
                eng[s] = cost + tailPenalty
            }
        }
        if !pins.isEmpty {
            eng = eng.filter { s, _ in !pins.contains { $0.overlaps(s) } }
            for p in pins where p.lowerBound < p.upperBound && p.upperBound <= n { eng[p] = 0 }
        }
        return eng
    }

    private func solve(_ raw: String, pins: [Range<Int>], allowPending: Bool, beforeNumber: Bool) -> (pieces: [MixedPiece], pending: String)? {
        let r = Array(raw)
        let n = r.count
        let lower = Array(raw.lowercased())
        func sub(_ a: Int, _ b: Int) -> String { String(r[a..<b]) }

        let eng = latinCosts(r, lower: lower, pins: pins, allowPending: allowPending, beforeNumber: beforeNumber)
        guard !eng.isEmpty else { return nil }

        var starts = Set(eng.keys.map(\.lowerBound)); starts.insert(n)
        var best = [[Double]](repeating: [.infinity, .infinity], count: n + 1)
        var back = [[(from: Int, state: Int)?]](repeating: [nil, nil], count: n + 1)
        best[0][1] = 0
        let byLo = Dictionary(grouping: eng.keys, by: \.lowerBound)
        let pinned = { (a: Int, b: Int) in pins.contains { $0.overlaps(a..<b) } }
        for i in 0..<n {
            for state in 0...1 where best[i][state] < .infinity {
                let b = best[i][state]
                for s in byLo[i] ?? [] {
                    let total = b + eng[s]!
                    if total < best[s.upperBound][1] { best[s.upperBound][1] = total; back[s.upperBound][1] = (i, state) }
                }
                guard state == 1 else { continue }
                for j in starts where j > i && !pinned(i, j) {
                    guard let p = parse(sub(i, j), allowPending: allowPending && j == n) else { continue }
                    var cost = pendingOnlyKanaCost
                    if !p.kana.isEmpty {
                        guard let conv = conversion(p.kana) else { continue }
                        cost = Double(conv.cost)
                    }
                    let total = b + cost
                    if total < best[j][0] { best[j][0] = total; back[j][0] = (i, 1) }
                }
            }
        }
        var state = best[n][0] <= best[n][1] ? 0 : 1
        guard best[n][state] < .infinity else { return nil }
        var pieces: [MixedPiece] = []
        var pending = ""
        var pos = n
        while pos > 0, let prev = back[pos][state] {
            let rawPart = sub(prev.from, pos)
            if state == 1 {
                pieces.append(MixedPiece(role: .latin, raw: rawPart, text: form(rawPart)))
            } else if let p = parse(rawPart, allowPending: allowPending && pos == n) {
                if pos == n { pending = p.pending }
                pieces.append(MixedPiece(role: .kana, raw: rawPart, text: p.kana))
            }
            pos = prev.from
            state = prev.state
        }
        guard pieces.contains(where: \.isEnglish) else { return nil }
        return (pieces.reversed(), pending)
    }

    func identifierSpan(_ chars: [Character], from i: Int, final: Bool) -> Range<Int>? {
        guard let j = identifierEnd(chars, from: i, final: final) else { return nil }
        let run = Array(chars[i..<j])
        guard let first = run.firstIndex(of: "_"), let lastU = run.lastIndex(of: "_") else { return nil }
        var lo = i
        if first > 0, run[..<first].allSatisfy(\.isLetter) {
            let dunder = first + 1 < run.count && run[first + 1] == "_"
            let head = Array(run[..<first])
            lo = i + head.count - kanaSplit(Array(head.reversed()), dunder: dunder) { String($0.reversed()) }
        }
        var hi = j
        let tail = Array(run[(lastU + 1)...])
        if !tail.isEmpty, tail.allSatisfy(\.isLetter) {
            let dunder = lastU > 0 && run[lastU - 1] == "_"
            let pending = j == chars.count && !final
            hi = i + lastU + 1 + kanaSplit(tail, dunder: dunder, allowPending: pending) { String($0) }
        }
        return lo..<hi
    }

    private func kanaSplit(_ chars: [Character], dunder: Bool, allowPending: Bool = false, order: ([Character]) -> String) -> Int {
        let n = chars.count
        var best = (n, Double.infinity)
        for k in (dunder ? 0 : 1)...n {
            let word = order(Array(chars[..<k])).lowercased()
            var kana = 0.0
            if k < n {
                guard let p = parse(order(Array(chars[k...])), allowPending: allowPending) else { continue }
                guard !p.kana.isEmpty else { continue }
                do {
                    guard let conv = conversion(p.kana) else { continue }
                    kana = Double(conv.cost)
                }
            }
            let english = word.isEmpty ? 0 : (word.count >= 2 ? wordCost(word) : nil) ?? (unknownBase + unknownPer * Double(word.count))
            if english + kana < best.1 { best = (k, english + kana) }
        }
        return best.0
    }

    func identifierEnd(_ chars: [Character], from i: Int, final: Bool) -> Int? {
        func isIdent(_ c: Character) -> Bool { c.isASCII && (c.isLetter || c.isNumber || c == "_") }
        guard isIdent(chars[i]), i == 0 || !isIdent(chars[i - 1]) else { return nil }
        var j = i
        while j < chars.count, isIdent(chars[j]) { j += 1 }
        let run = chars[i..<j]
        var underscores = run.filter { $0 == "_" }.count
        if !final, j == chars.count { underscores -= run.reversed().prefix { $0 == "_" }.count }
        guard underscores > 0, run.filter({ $0.isLetter }).count >= 2 else { return nil }
        return j
    }

    public func isWordLike(_ lower: String) -> Bool { lower.count >= 2 && wordCost(lower) != nil }

    public func cost(of plan: MixedPlan) -> Double {
        var total = 0.0
        for piece in plan.pieces {
            switch piece.role {
            case .literal: break
            case .latin:
                total += wordCost(piece.raw.lowercased()) ?? (switchCost + unknownBase + unknownPer * Double(piece.raw.count))
            case .kana:
                total += conversion(piece.text).map { Double($0.cost) } ?? 20000
            }
        }
        return total
    }

    public func tailStarts(raw: String, pins: [Range<Int>] = []) -> [Int] {
        let chars = Array(raw)
        let n = chars.count
        var lo = n
        while lo > 0, chars[lo - 1].isASCII, chars[lo - 1].isLetter, n - lo < 24 { lo -= 1 }
        lo = max(lo, pins.map(\.upperBound).filter { $0 <= n }.max() ?? 0)
        var scored: [(Int, Double)] = []
        for start in lo..<n {
            let word = String(chars[start..<n]).lowercased()
            var before = 0.0
            if start > lo {
                guard let p = parse(String(chars[lo..<start]), allowPending: false), let conv = conversion(p.kana) else { continue }
                before = Double(conv.cost)
            }
            let known = word.count >= 2 ? wordCost(word) : nil
            let cost = known ?? (unknownBase + unknownPer * Double(word.count) + (word.count < 3 ? shortPenalty * 2 : 0))
            scored.append((start, before + cost))
        }
        return scored.sorted { $0.1 < $1.1 }.map(\.0)
    }
}
