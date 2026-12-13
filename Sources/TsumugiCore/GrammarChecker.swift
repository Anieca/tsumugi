import Foundation

public struct ScoredToken {
    public var text: String
    public var probability: Float
    /// その位置でモデルが続きそうだと見ているトークン (確率の高い順)。
    public var alternatives: [(text: String, probability: Float)]

    public init(text: String, probability: Float, alternatives: [(text: String, probability: Float)]) {
        self.text = text
        self.probability = probability
        self.alternatives = alternatives
    }
}

public protocol TextScorer: AnyObject {
    func tokens(text: String, leftContext: String, alternatives: Int) -> [ScoredToken]
    func logProbability(text: String, leftContext: String) -> Float?
}

// 根拠: 脱字を別の文字で置き換えると意味が変わり得るため、置換を助詞間に限定した。260 文での測定は docs/DESIGN.md を参照。
public final class GrammarChecker {
    public enum Kind: String { case duplicate, substitute, insert }

    public struct Candidate {
        public var kind: Kind
        public var correction: Correction
    }

    private let scorer: TextScorer
    public var suspicion: Float = 0.03
    /// 疑う場所を外から決める役 (誤字検出モデルなど)。文を受け取り、誤りらしい範囲 (Character で数える) を返す。
    /// nil なら、モデルの確率が `suspicion` を下回るトークンを疑う。
    public var siteFinder: ((String) -> [Range<Int>])?
    /// siteFinder があるときも、確率の低いトークンを合わせて疑う。
    public var alsoUseSuspicion = false
    /// 種類ごとの、自然さの伸び (対数) の下限。
    public var minimumGain: [Kind: Float] = [.duplicate: 4, .substitute: 6, .insert: 5]

    public init(scorer: TextScorer) { self.scorer = scorer }

    private static let particles: Set<Character> = ["を", "が", "に", "で", "は", "と", "も", "へ"]

    /// - Parameter startsMidway: 文章が入力欄の途中から始まっている (先頭の語が切れているかもしれない)。
    /// - Parameter keeping: 自分で選んで覚えさせた語。そこを書き換える直しは出さない。
    public func check(_ text: String, startsMidway: Bool = false, ignoring: Set<String> = [], keeping: Set<String> = [],
                      isCancelled: () -> Bool = { false }) -> Correction? {
        candidates(text, startsMidway: startsMidway, isCancelled: isCancelled)
            .filter { $0.correction.gain >= (minimumGain[$0.kind] ?? 5) && !ignoring.contains($0.correction.key) && !$0.correction.touches(keeping, in: text) }
            .max { $0.correction.gain < $1.correction.gain }?.correction
    }

    public func candidates(_ text: String, startsMidway: Bool = false, isCancelled: () -> Bool = { false }) -> [Candidate] {
        let sentence = LastSentence(text, startsMidway: startsMidway)
        guard sentence.range.count >= 4 else { return [] }
        let chars = sentence.chars
        let start = sentence.range.lowerBound, end = sentence.range.upperBound
        let firstSite = sentence.cutMidway ? 4 : 1
        let complete = end < chars.count
        let s = Array(chars[sentence.range])
        let left = String(chars[..<start].suffix(100))
        let tokens = scorer.tokens(text: String(s), leftContext: left, alternatives: 4)
        // 外部: zenz は半角の空白を全角にしてから読む。文字数は変わらないので、空白をそろえて比べる
        func spaces(_ t: String) -> String { t.replacingOccurrences(of: "\u{3000}", with: " ") }
        guard !tokens.isEmpty, spaces(tokens.map(\.text).joined()) == spaces(String(s)) else { return [] }
        let base = tokens.reduce(Float(0)) { $0 + log(max($1.probability, 1e-30)) }

        var offsets: [Int] = []
        var o = 0
        for t in tokens { offsets.append(o); o += t.text.count }

        var sites = Set<Int>()
        if let siteFinder {
            // 指摘された範囲に重なるトークンと、その前後 1 つ (抜けた文字は範囲の外側の境目にあることがある)
            // 外部: 誤字検出モデルは句点で終わる文で学習されていて、句点がないと誤りを見逃す。元の文末の記号か「。」を付けて渡す
            let mark = complete && LastSentence.terminators.contains(chars[end]) && !chars[end].isNewline ? chars[end] : "。"
            for r in siteFinder(String(s) + String(mark)) {
                for (i, t) in tokens.enumerated() where offsets[i] < r.upperBound && offsets[i] + t.text.count > r.lowerBound {
                    sites.insert(i)
                    if i > 0 { sites.insert(i - 1) }
                    if i + 1 < tokens.count { sites.insert(i + 1) }
                }
            }
        }
        if siteFinder == nil || alsoUseSuspicion {
            for (i, t) in tokens.enumerated() where t.probability < suspicion {
                sites.insert(i)
                if i > 0 { sites.insert(i - 1) }
            }
        }
        var edits: [String: (Kind, Range<Int>, String)] = [:]   // 直した文 → (種類, 置き換える範囲, 置き換え)
        func add(_ kind: Kind, _ range: Range<Int>, _ rep: String) {
            let fixed = String(s[..<range.lowerBound]) + rep + String(s[range.upperBound...])
            if edits[fixed] == nil { edits[fixed] = (kind, range, rep) }
        }
        for i in sites.sorted() {
            let t = tokens[i], at = offsets[i]
            guard at >= firstSite else { continue }
            for n in 1...6 where at >= n && at + n <= s.count && s[(at - n)..<at] == s[at..<(at + n)] {
                if n == 1 ? !Self.isHiragana(s[at]) : !s[at..<(at + n)].allSatisfy(Proofreader.isJapanese) { continue }
                add(.duplicate, at..<(at + n), "")
            }
            let particle = t.text.count == 1 && Self.particles.contains(t.text.first!)
            let last = i == tokens.count - 1
            for alt in t.alternatives where alt.text.count == 1 && Self.isHiragana(alt.text.first!) && alt.text != t.text {
                // 文が終わっていないとき、末尾の文字は続きしだいなので入れ替えない
                if particle && Self.particles.contains(alt.text.first!) && (!last || complete) { add(.substitute, at..<(at + 1), alt.text) }
                // 日本語の続きにだけ補う (文頭や英数字のあとには補わない)
                if Proofreader.isJapanese(s[at - 1]) { add(.insert, at..<at, alt.text) }
            }
        }
        var out: [Candidate] = []
        for (fixed, e) in edits {
            if isCancelled() { return [] }
            guard let p = scorer.logProbability(text: fixed, leftContext: left) else { continue }
            let (kind, range, rep) = e
            let c = sentence.correction(in: sentence.range, range: range, replacement: rep,
                                        margin: 2, gain: p - base, textGain: p - base)
            out.append(Candidate(kind: kind, correction: c))
        }
        return out
    }

    static func isHiragana(_ c: Character) -> Bool {
        guard let v = c.unicodeScalars.first?.value else { return false }
        return (0x3041...0x3096).contains(v)
    }
}
