import Foundation

public protocol ProofreadScorer: AnyObject {
    func reconvert(reading: String, leftContext: String, isCancelled: () -> Bool) -> String?
    func logProbability(surface: String, reading: String, leftContext: String) -> Float?
    func logProbability(text: String, leftContext: String) -> Float?
}

public struct Correction: Equatable {
    public var from: String
    public var to: String
    public var tail: String
    public var fixedTail: String
    public var gain: Float
    public var textGain: Float

    public var key: String { from + "→" + to }

    public init(from: String, to: String, tail: String, fixedTail: String, gain: Float, textGain: Float = 0) {
        self.from = from
        self.to = to
        self.tail = tail
        self.fixedTail = fixedTail
        self.gain = gain
        self.textGain = textGain
    }
}

public struct CorrectionEdit: Equatable {
    public var extend: Int
    public var ranged: String
    public var plain: String
}

extension Correction {
    ///
    ///
    // 外部: Chromium 系のアプリ (Electron) では、範囲を指定した置き換えだけだと Tab がアプリにも渡ってフォーカスが移る。範囲の指定なしで 2 文字以上入れると渡らない
    // 外部: 同じアプリで、範囲の指定なしで入れるのが 1 文字だとふつうの打鍵として扱われて失われ、範囲を指定する側が空文字列だと何も消えない
    public func edit(before: String) -> CorrectionEdit {
        let fixed = Array(fixedTail)
        let need = max(0, 3 - fixed.count)
        let borrowed = Array(before.suffix(need))
        let usable = borrowed.count == need && borrowed.allSatisfy { !$0.isNewline && String($0).utf16.count == 1 && $0 != "\u{FFFD}" }
        guard usable else { return CorrectionEdit(extend: 0, ranged: fixedTail, plain: "") }
        let all = borrowed + fixed
        return CorrectionEdit(extend: need, ranged: String(all.dropLast(2)), plain: String(all.suffix(2)))
    }

    func changedRange(in text: String) -> Range<Int>? {
        let t = Array(tail), f = Array(fixedTail)
        let start = text.count - t.count
        guard start >= 0 else { return nil }
        var p = 0
        while p < t.count, p < f.count, t[p] == f[p] { p += 1 }
        var q = 0
        while q < t.count - p, q < f.count - p, t[t.count - 1 - q] == f[f.count - 1 - q] { q += 1 }
        return (start + p)..<max(start + p, text.count - q)
    }

    public func touches(_ terms: Set<String>, in text: String) -> Bool {
        guard !terms.isEmpty, let changed = changedRange(in: text) else { return false }
        let chars = Array(text)
        for term in terms {
            let w = Array(term)
            guard w.count >= 2, w.count <= chars.count else { continue }
            for i in 0...(chars.count - w.count) where chars[i] == w[0] && Array(chars[i..<(i + w.count)]) == w {
                if changed.isEmpty ? (i < changed.lowerBound && changed.lowerBound < i + w.count) : changed.overlaps(i..<(i + w.count)) { return true }
            }
        }
        return false
    }
}

///
public final class Proofreader {
    private let converter: Converter
    private let scorer: ProofreadScorer

    // 根拠: 2 つのしきい値は、自分の過去の文章 538 文で、提案 16 件のうち誤提案 3 件・表記の好み 3 件に収まった値 (docs/DESIGN.md)
    public var minimumGain: Float = 3
    public var minimumTextGain: Float = 2

    private var cache: [String: [Found]] = [:]
    private let lock = NSLock()

    public init(converter: Converter, scorer: ProofreadScorer) {
        self.converter = converter
        self.scorer = scorer
    }

    private struct Found {
        var range: Range<Int>
        var replacement: String
        var gain: Float
        var textGain: Float
    }

    private static let terminators: Set<Character> = ["。", "！", "？", "!", "?", "\n", "\r"]
    private static let maxSentence = 120
    private static let contextLimit = 290

    public func check(_ text: String, startsMidway: Bool = false, ignoring: Set<String> = [], keeping: Set<String> = [],
                      isCancelled: () -> Bool = { false }) -> Correction? {
        candidates(text, startsMidway: startsMidway, isCancelled: isCancelled)
            .filter { $0.gain >= minimumGain && $0.textGain >= minimumTextGain && !ignoring.contains($0.key) && !$0.touches(keeping, in: text) }
            .max { $0.gain < $1.gain }
    }

    public func candidates(_ text: String, startsMidway: Bool = false, isCancelled: () -> Bool = { false }) -> [Correction] {
        let chars = Array(text)
        var end = chars.count
        while end > 0, Self.terminators.contains(chars[end - 1]) || chars[end - 1].isWhitespace { end -= 1 }
        var start = end
        while start > 0, !Self.terminators.contains(chars[start - 1]), end - start < Self.maxSentence { start -= 1 }
        let cutMidway = start > 0 && !Self.terminators.contains(chars[start - 1]) || start == 0 && (startsMidway || chars.count >= Self.contextLimit)

        var all: [Correction] = []
        var i = start
        var first = true
        while i < end {
            guard Self.isJapanese(chars[i]) else { i += 1; continue }
            var j = i
            while j < end, Self.isJapanese(chars[j]) { j += 1 }
            defer { i = j; first = false }
            let headMayBeCutOff = first && cutMidway && i == start
            if headMayBeCutOff { continue }
            guard j - i >= 3 else { continue }
            if isCancelled() { return [] }
            let run = Array(chars[i..<j])
            for f in found(run: String(run), left: String(chars[..<i].suffix(100)), isCancelled: isCancelled) {
                let lo = max(0, f.range.lowerBound - 1), hi = min(run.count, f.range.upperBound + 1)
                let c = Correction(
                    from: String(run[lo..<hi]),
                    to: String(run[lo..<f.range.lowerBound]) + f.replacement + String(run[f.range.upperBound..<hi]),
                    tail: String(chars[(i + f.range.lowerBound)...]),
                    fixedTail: f.replacement + String(chars[(i + f.range.upperBound)...]),
                    gain: f.gain, textGain: f.textGain)
                all.append(c)
            }
        }
        return all
    }

    private func found(run: String, left: String, isCancelled: () -> Bool) -> [Found] {
        let key = left.suffix(40) + "\u{0}" + run
        lock.lock()
        let hit = cache[key]
        lock.unlock()
        if let hit { return hit }
        guard let result = evaluate(run: run, left: left, isCancelled: isCancelled) else { return [] }
        lock.lock()
        if cache.count > 300 { cache.removeAll() }
        cache[key] = result
        lock.unlock()
        return result
    }

    private func evaluate(run: String, left: String, isCancelled: () -> Bool) -> [Found]? {
        let reading = Self.reading(of: run)
        guard !reading.isEmpty, reading.allSatisfy({ $0.isKana }) else { return [] }
        guard let again = scorer.reconvert(reading: reading, leftContext: left, isCancelled: isCancelled) else {
            return isCancelled() ? nil : []
        }
        guard again != run, again.allSatisfy(Self.isJapanese),
              converter.match(reading: reading, surface: again) != nil,
              let base = scorer.logProbability(surface: run, reading: reading, leftContext: left),
              let baseText = scorer.logProbability(text: run, leftContext: left) else { return [] }
        let a = Array(run)
        var out: [Found] = []
        for h in Self.hunks(a, Array(again)).prefix(6) {
            if isCancelled() { return nil }
            let fixed = String(a[..<h.range.lowerBound]) + h.replacement + String(a[h.range.upperBound...])
            guard let p = scorer.logProbability(surface: fixed, reading: reading, leftContext: left),
                  let t = scorer.logProbability(text: fixed, leftContext: left) else { continue }
            out.append(Found(range: h.range, replacement: h.replacement, gain: p - base, textGain: t - baseText))
        }
        return out
    }

    static func isJapanese(_ c: Character) -> Bool {
        guard let v = c.unicodeScalars.first?.value else { return false }
        return (0x3041...0x309F).contains(v) || (0x30A0...0x30FF).contains(v) || (0x4E00...0x9FFF).contains(v) || v == 0x3005
    }

    public static func reading(of text: String) -> String {
        let ns = text as NSString
        let tok = CFStringTokenizerCreate(nil, ns, CFRangeMake(0, ns.length), kCFStringTokenizerUnitWordBoundary,
                                          Locale(identifier: "ja") as CFLocale)
        var out = ""
        var pos = 0
        while CFStringTokenizerAdvanceToNextToken(tok) != [] {
            let r = CFStringTokenizerGetCurrentTokenRange(tok)
            if r.location > pos { out += ns.substring(with: NSRange(location: pos, length: r.location - pos)).hiragana }
            let surface = ns.substring(with: NSRange(location: r.location, length: r.length))
            var reading = surface.hiragana
            if surface.contains(where: { !$0.isKana }),
               let latin = CFStringTokenizerCopyCurrentTokenAttribute(tok, kCFStringTokenizerAttributeLatinTranscription) as? String {
                let m = NSMutableString(string: latin)
                CFStringTransform(m, nil, kCFStringTransformLatinHiragana, false)
                reading = m as String
            }
            out += reading
            pos = r.location + r.length
        }
        if pos < ns.length { out += ns.substring(from: pos).hiragana }
        return out
    }

    struct Hunk: Equatable {
        var range: Range<Int>
        var replacement: String
    }

    static func hunks(_ a: [Character], _ b: [Character]) -> [Hunk] {
        let n = a.count, m = b.count
        var dp = [[Int]](repeating: [Int](repeating: 0, count: m + 1), count: n + 1)
        for i in stride(from: n - 1, through: 0, by: -1) {
            for j in stride(from: m - 1, through: 0, by: -1) {
                dp[i][j] = a[i] == b[j] ? dp[i + 1][j + 1] + 1 : max(dp[i + 1][j], dp[i][j + 1])
            }
        }
        var out: [Hunk] = []
        var i = 0, j = 0, si = 0, sj = 0
        func flush() {
            if si < i || sj < j { out.append(Hunk(range: si..<i, replacement: String(b[sj..<j]))) }
        }
        while i < n, j < m {
            if a[i] == b[j] {
                flush()
                i += 1; j += 1
                si = i; sj = j
            } else if dp[i + 1][j] >= dp[i][j + 1] {
                i += 1
            } else {
                j += 1
            }
        }
        i = n; j = m
        flush()
        return out
    }
}
