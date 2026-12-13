import Foundation

public final class LatinLexicon {
    static let maxLength = 30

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
        guard lower.count >= 2, lower.count <= Self.maxLength, lower.allSatisfy({ $0.isASCII && ($0.isLetter || $0 == "-" || $0 == "'") }) else { return }
        lock.withLock { words[lower, default: Entry()].forms[surface, default: 0] += weight }
        scheduleSave()
    }

    fileprivate func wasRejected(_ lower: String) -> Bool {
        lock.withLock { (words[lower]?.rejected ?? 0) > 0 }
    }

    public func reject(_ lower: String) {
        lock.withLock { words[lower, default: Entry()].rejected += 1 }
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

    public static let presets = Set("""
        async await break case catch class const continue default defer else enum export extends false
        for from func function guard import interface let new null private public return static struct
        switch throw true try type undefined using var while yield
        array bool boolean build button cache callback client code commit config console context
        data date debug deploy docker error event file filter foo bar form framework git github gitlab
        graphql header hook html http https index input javascript json kotlin kubernetes linux
        list log login main map memo merge mine mode module node npm object output package
        patch path plugin post postgres python query react redis release request response review
        ruby rust script server shell sql string swift table test time token typescript unicode
        user value version view web workflow yaml
        amazon android apple aws azure chatgpt chrome claude codex cursor figma gmail google
        iphone ipad jira mac microsoft notion openai safari sansan slack teams vscode windows zoom
        api cli cpu css csv db dns gpu gui ide ime ios llm pdf sdk ssh url usb vpn xml
        """.split(whereSeparator: \.isWhitespace).map(String.init))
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
           mixed?.isWordLike(raw.lowercased()) != true,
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
    public var usesPresets = true

    private var conversions: [String: Conversion?] = [:]

    public init(converter: Converter, lexicon: LatinLexicon) {
        self.converter = converter
        self.lexicon = lexicon
    }

    private func parse(_ raw: String, allowPending: Bool) -> (kana: String, pending: String)? {
        guard !raw.isEmpty, !raw.contains(where: \.isUppercase) else { return nil }
        let c = Composer(raw, final: !allowPending)
        let kana = c.kana
        return kana.contains(where: \.isASCII) ? nil : (kana, c.pending)
    }

    private func conversion(_ kana: String) -> Conversion? {
        if let hit = conversions[kana] { return hit }
        let c = converter.convert(kana).first
        if conversions.count > 5000 { conversions.removeAll() }
        conversions[kana] = c
        return c
    }

    private let learnedCost = 2000.0
    private func wordCost(_ word: String, presets: Bool = true) -> Double? {
        if lexicon.lookup(word) != nil { return learnedCost }
        return presets && usesPresets && LatinLexicon.presets.contains(word) && !lexicon.wasRejected(word) ? 7000 : nil
    }

    public func form(_ raw: String) -> String {
        if raw.contains(where: \.isUppercase) { return raw }
        return lexicon.lookup(raw)?.form ?? raw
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
        func isWordChar(_ i: Int) -> Bool {
            let c = chars[i]
            return Spacing.isLatin(c) || (c == "-" && i > 0 && Spacing.isLatin(chars[i - 1]))
        }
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
            let word = isWordChar(i)
            while j < chars.count, isWordChar(j) == word, ident.map({ j < $0.lowerBound || j >= $0.upperBound }) ?? true { j += 1 }
            if j == i { j += 1 }
            let part = String(chars[i..<j])
            let last = j == chars.count
            if word {
                let local = pins.compactMap { p -> Range<Int>? in
                    p.lowerBound >= i && p.upperBound <= j ? (p.lowerBound - i)..<(p.upperBound - i) : nil
                }
                if i > 0, Spacing.isDigit(chars[i - 1]), local.isEmpty, j > i + 1,
                   Composer(part.lowercased(), final: false).units.first?.stray == true,
                   parse(String(chars[(i + 1)..<j]), allowPending: last && !final) != nil {
                    let letter = String(chars[i])
                    pieces.append(MixedPiece(role: .latin, raw: letter, text: letter))
                    i += 1
                    continue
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

    private func solve(_ raw: String, pins: [Range<Int>], allowPending: Bool, beforeNumber: Bool) -> MixedPlan? {
        let r = Array(raw), lower = Array(raw.lowercased()), n = r.count
        let japanese = parse(raw, allowPending: allowPending) != nil
        var words: [Range<Int>: Double] = [:]
        for i in r.indices {
            let capitals = r[i...].prefix(while: \.isUppercase).count
            if capitals > 1 { words[i..<(i + capitals)] = 2000 }
            var knownEnd = i
            for j in (i + 1)...min(n, i + LatinLexicon.maxLength) {
                let word = String(lower[i..<j])
                if capitals > 0 {
                    if capitals > 1 && j <= i + capitals { continue }
                    if r[j - 1].isUppercase, knownEnd > i, j - 1 > knownEnd,
                       parse(String(r[knownEnd..<(j - 1)]), allowPending: false) != nil { break }
                    if isWordLike(word) { knownEnd = j }
                    let extra = j - knownEnd
                    words[i..<j] = 2000 + 1500 * Double(knownEnd > i && extra == 1 ? 2 : extra)
                } else if j > i + 1, r[j - 1].isUppercase {
                    let prefix = String(lower[i..<(j - 1)])
                    if beforeNumber, (prefix.count == 1 || isWordLike(prefix)),
                       i == 0 || parse(String(r[..<i]), allowPending: false) != nil {
                        words[i..<n] = 2000
                    }
                    break
                } else if let cost = wordCost(word, presets: !japanese) {
                    if cost == learnedCost || parse(word, allowPending: allowPending && j == n) == nil {
                        words[i..<j] = cost
                    }
                }
            }
        }
        for pin in pins {
            words = words.filter { !$0.key.overlaps(pin) }
            words[pin] = 0
        }
        guard !words.isEmpty else { return nil }

        typealias Path = (cost: Double, pieces: [MixedPiece])
        var best: [Int: Path] = [0: (0, [])]
        func preceding(_ end: Int) -> (path: Path, pending: String)? {
            var result = best[end].map { (path: $0, pending: "") }
            for start in best.keys.sorted() where start < end {
                let path = best[start]!
                guard !pins.contains(where: { $0.overlaps(start..<end) }) else { continue }
                let part = String(r[start..<end]), pending = allowPending && end == n
                let reading: (kana: String, pending: String)
                if !pins.isEmpty && !part.contains(where: \.isUppercase) {
                    let c = Composer(part, final: !pending)
                    reading = (c.kana, c.pending)
                } else if let parsed = parse(part, allowPending: pending) {
                    reading = parsed
                } else { continue }
                let cost = path.cost + Double(conversion(reading.kana)?.cost ?? 300)
                guard cost < result?.path.cost ?? .infinity else { continue }
                let piece = MixedPiece(role: .kana, raw: part, text: reading.kana)
                result = ((cost, path.pieces + [piece]), reading.pending)
            }
            return result
        }
        let groups = Dictionary(grouping: words.keys, by: \.lowerBound)
        for i in groups.keys.sorted() {
            guard let prefix = preceding(i)?.path else { continue }
            for span in groups[i]! {
                let cost = prefix.cost + words[span]!
                guard cost < best[span.upperBound]?.cost ?? .infinity else { continue }
                let part = String(r[span])
                let piece = MixedPiece(role: .latin, raw: part, text: form(part))
                best[span.upperBound] = (cost, prefix.pieces + [piece])
            }
        }
        guard let (path, pending) = preceding(n), path.pieces.contains(where: \.isEnglish) else { return nil }
        return MixedPlan(pieces: path.pieces, pending: pending)
    }

    private func identifierSpan(_ chars: [Character], from i: Int, final: Bool) -> Range<Int>? {
        func isIdent(_ c: Character) -> Bool { Spacing.isAlnum(c) || c == "_" }
        guard i == 0 || !isIdent(chars[i - 1]) else { return nil }
        let run = Array(chars[i...].prefix(while: isIdent))
        let j = i + run.count
        guard let first = run.firstIndex(of: "_"), let lastU = run.lastIndex(of: "_"),
              final || j < chars.count || run[first...].contains(where: { $0 != "_" }),
              run.filter(\.isLetter).count >= 2 else { return nil }
        var lo = i
        if first > 0, run[..<first].allSatisfy(\.isLetter) {
            let dunder = first + 1 < run.count && run[first + 1] == "_"
            let head = Array(run[..<first])
            lo = i + head.count - (splits(Array(head.reversed()), dunder: dunder, reversed: true).first ?? head.count)
        }
        var hi = j
        let tail = Array(run[(lastU + 1)...])
        if !tail.isEmpty, tail.allSatisfy(\.isLetter) {
            let dunder = lastU > 0 && run[lastU - 1] == "_"
            let pending = j == chars.count && !final
            hi = i + lastU + 1 + (splits(tail, dunder: dunder, allowPending: pending).first ?? tail.count)
        }
        return lo..<hi
    }

    private func splits(_ chars: [Character], dunder: Bool = false, reversed: Bool = false, allowPending: Bool = false) -> [Int] {
        func text(_ part: ArraySlice<Character>) -> String { reversed ? String(part.reversed()) : String(part) }
        var ranked: [(Int, Double)] = []
        for k in (dunder ? 0 : 1)...chars.count {
            let word = text(chars[..<k]).lowercased()
            if !reversed, k == 1, k < chars.count, RomajiTable.prefixes.contains(word),
               "aiueo".contains(chars[k]) { continue }
            var cost = word.isEmpty ? 0 : latinCost(word)
            if k < chars.count {
                guard let p = parse(text(chars[k...]), allowPending: allowPending),
                      !p.kana.isEmpty, let conv = conversion(p.kana) else { continue }
                cost += Double(conv.cost)
            }
            ranked.append((k, cost))
        }
        return ranked.sorted { $0.1 < $1.1 }.map(\.0)
    }

    private func latinCost(_ word: String) -> Double {
        wordCost(word) ?? (3000 + 1500 * Double(word.count))
    }

    public func isWordLike(_ lower: String) -> Bool { lower.count >= 2 && wordCost(lower) != nil }

    public func cost(of plan: MixedPlan) -> Double {
        var total = 0.0
        for piece in plan.pieces {
            switch piece.role {
            case .literal: break
            case .latin:
                total += latinCost(piece.raw.lowercased())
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
        guard lo < n else { return [] }
        return splits(Array(chars[lo...].reversed()), reversed: true).map { n - $0 }
    }
}
