import Foundation

enum RomajiTable {
    static let table: [String: String] = build()
    static let prefixes = Set(table.keys.flatMap { key in
        (1..<key.count).map { String(key.prefix($0)) }
    })

    private static func build() -> [String: String] {
        var t: [String: String] = [:]
        let vowels = ["a", "i", "u", "e", "o"]
        func row(_ prefix: String, _ kana: [String]) {
            for (v, k) in zip(vowels, kana) where !k.isEmpty { t[prefix + v] = k }
        }
        for (prefix, kana) in ["": "あいうえお", "k": "かきくけこ", "s": "さしすせそ", "t": "たちつてと",
                               "n": "なにぬねの", "h": "はひふへほ", "m": "まみむめも", "r": "らりるれろ",
                               "g": "がぎぐげご", "z": "ざじずぜぞ", "d": "だぢづでど", "b": "ばびぶべぼ",
                               "p": "ぱぴぷぺぽ", "c": "かしくせこ", "l": "ぁぃぅぇぉ", "x": "ぁぃぅぇぉ"] {
            row(prefix, kana.map(String.init))
        }
        row("y", ["や", "", "ゆ", "いぇ", "よ"])
        row("w", ["わ", "うぃ", "う", "うぇ", "を"])
        row("f", ["ふぁ", "ふぃ", "ふ", "ふぇ", "ふぉ"])
        row("j", ["じゃ", "じ", "じゅ", "じぇ", "じょ"])
        row("v", ["ゔぁ", "ゔぃ", "ゔ", "ゔぇ", "ゔぉ"])
        row("q", ["くぁ", "くぃ", "く", "くぇ", "くぉ"])
        let small = ["ゃ", "ぃ", "ゅ", "ぇ", "ょ"]
        for (prefix, stem) in zip("kstnhmrgzdbpjcf", "きしちにひみりぎじぢびぴじちふ") {
            row(String(prefix) + "y", small.map { String(stem) + $0 })
        }
        row("sh", ["しゃ", "し", "しゅ", "しぇ", "しょ"])
        row("ch", ["ちゃ", "ち", "ちゅ", "ちぇ", "ちょ"])
        row("ts", ["つぁ", "つぃ", "つ", "つぇ", "つぉ"])
        for (prefix, stem) in ["th": "て", "dh": "で"] { row(prefix, small.map { stem + $0 }) }
        row("wh", ["うぁ", "うぃ", "う", "うぇ", "うぉ"])
        for (prefix, stem) in ["tw": "と", "dw": "ど", "kw": "く", "gw": "ぐ"] {
            row(prefix, "ぁぃぅぇぉ".map { stem + String($0) })
        }
        row("ly", small)
        row("xy", small)
        for (k, v) in [
            "nn": "ん", "n'": "ん", "xn": "ん",
            "ltu": "っ", "xtu": "っ", "ltsu": "っ", "xtsu": "っ",
            "lwa": "ゎ", "xwa": "ゎ", "lka": "ヵ", "xka": "ヵ", "lke": "ヶ", "xke": "ヶ",
            "-": "ー", ",": "、", ".": "。", "/": "・", "[": "「", "]": "」",
            "?": "？", "!": "！", "~": "〜", "(": "（", ")": "）",
            "\"": "”", "#": "＃", "$": "＄", "&": "＆", "*": "＊", "+": "＋", ":": "：", ";": "；",
            "<": "＜", "=": "＝", ">": "＞", "@": "＠", "\\": "＼", "^": "＾", "_": "＿",
            "{": "｛", "|": "｜", "}": "｝",
            "z.": "…", "z,": "‥", "z-": "〜", "z/": "・", "z[": "『", "z]": "』",
            "zh": "←", "zj": "↓", "zk": "↑", "zl": "→",
        ] { t[k] = v }
        return t
    }
}

public struct Composer: Equatable {
    struct Unit: Equatable {
        var kana: String
        var raw: String
        var stray = false
        var numeric = false
        var isDigit: Bool { kana.count == 1 && kana.first.map(Spacing.isDigit) == true }
        var display: String { numeric ? raw : kana }
    }

    private(set) var units: [Unit] = []
    public private(set) var pending: String = ""

    public init() {}

    init(_ raw: String, final: Bool) {
        for key in raw { input(key) }
        if final { flush() }
    }

    public var isEmpty: Bool { units.isEmpty && pending.isEmpty }
    public var kana: String { units.map(\.display).joined() }
    public var raw: String { units.map(\.raw).joined() + pending }

    private var latinMode = false
    private var latinStart = 0

    public var direct = false {
        didSet {
            guard direct != oldValue else { return }
            if direct { flush() } else { latinMode = false }
        }
    }

    public mutating func input(_ c: Character) {
        if direct {
            emit(String(c), raw: String(c))
            return
        }
        if c.isUppercase, c.isASCII {
            flush()
            if !latinMode { latinStart = units.count }
            latinMode = true
        }
        if latinMode, c.isASCII, c.isLetter || c.isNumber || c == " " || c == "'" || c == "." || c == "-" {
            emit(String(c), raw: String(c))
            return
        }
        if Spacing.isDigit(c), pending.isEmpty, units.count >= 2, units[units.count - 2].isDigit {
            let index = units.count - 1
            units[index].numeric = [".", ",", "/", "-", ":"].contains(units[index].raw)
        }
        pending.append(c)
        resolve()
    }

    public mutating func backspace() {
        if !pending.isEmpty {
            pending.removeLast()
        } else if var last = units.popLast() {
            if !units.isEmpty { units[units.count - 1].numeric = false }
            last.kana.removeLast()
            if !last.kana.isEmpty {
                last.raw = Romaji.keys(for: last.kana)
                units.append(last)
            }
        }
        if latinMode, units.count <= latinStart { latinMode = false }
        reclaimStray()
    }

    private mutating func reclaimStray() {
        guard pending.isEmpty, !direct, !latinMode else { return }
        while let last = units.last, last.stray, RomajiTable.prefixes.contains(last.raw + pending) {
            pending = last.raw + pending
            units.removeLast()
        }
    }

    public mutating func flush() {
        if pending == "n" {
            emit("ん", raw: "n")
            pending = ""
        }
        while let c = pending.first {
            emit(String(c), raw: String(c))
            pending.removeFirst()
        }
    }

    public mutating func clear() {
        units.removeAll()
        pending = ""
        latinMode = false
    }

    private mutating func emit(_ kana: String, raw: String) {
        units.append(Unit(kana: kana, raw: raw))
    }

    private mutating func resolve() {
        resolveNext: while let first = pending.first, !RomajiTable.prefixes.contains(pending) {
            if let k = RomajiTable.table[pending] {
                emit(k, raw: pending)
                pending = ""
                return
            }
            if let second = pending.dropFirst().first {
                if first == "n", !"aiueoyn'".contains(second) {
                    emit("ん", raw: "n")
                    pending.removeFirst()
                    continue
                }
                if first == second, first.isLetter, first.isLowercase, !"aiueon".contains(first) {
                    emit("っ", raw: String(first))
                    pending.removeFirst()
                    continue
                }
                for cut in pending.indices.dropFirst().reversed() {
                    let key = String(pending[..<cut])
                    guard let kana = RomajiTable.table[key] else { continue }
                    emit(kana, raw: key)
                    pending.removeSubrange(..<cut)
                    continue resolveNext
                }
            }
            units.append(Unit(kana: String(first), raw: String(first), stray: true))
            pending.removeFirst()
        }
    }
}

public extension String {
    var katakana: String {
        String(String.UnicodeScalarView(unicodeScalars.map { s in
            (0x3041...0x3096).contains(s.value) ? Unicode.Scalar(s.value + 0x60)! : s
        }))
    }

    var hiragana: String {
        String(String.UnicodeScalarView(unicodeScalars.map { s in
            (0x30A1...0x30F6).contains(s.value) ? Unicode.Scalar(s.value - 0x60)! : s
        }))
    }
}

extension Character {
    var isKana: Bool {
        guard let v = unicodeScalars.first?.value else { return false }
        return (0x3041...0x309F).contains(v) || (0x30A0...0x30FF).contains(v)
    }
}

public enum Romaji {
    private static let spellings = Dictionary(grouping: RomajiTable.table.keys, by: { RomajiTable.table[$0]! })
    private static let inverse = spellings.compactMapValues { keys in
        func rank(_ k: String) -> (Int, Int, String) { (k.count, "clxq".contains(k.first!) ? 1 : 0, k) }
        return keys.filter { $0 != "n'" && $0 != "xn" }.min { rank($0) < rank($1) }
    }

    public static func keys(for kana: String) -> String {
        let chars = Array(kana)
        var out = ""
        var i = 0
        while i < chars.count {
            if chars[i] == "っ", i + 1 < chars.count,
               let next = unit(chars, i + 1)?.0.first, !"aiueon".contains(next), next.isLetter {
                out.append(next)
                i += 1
                continue
            }
            if let (keys, len) = unit(chars, i) {
                out += keys
                i += len
            } else {
                out.append(chars[i])
                i += 1
            }
        }
        return out
    }

    public static func isTyping(_ pending: String, toward kana: String) -> Bool {
        guard !pending.isEmpty else { return true }
        let chars = Array(kana)
        guard !chars.isEmpty else { return false }
        for len in 1...min(2, chars.count) {
            if spellings[String(chars[..<len])]?.contains(where: { $0.hasPrefix(pending) }) == true { return true }
        }
        if chars[0] == "っ", pending.count == 1, !"aiueon".contains(pending), chars.count > 1 {
            return isTyping(pending, toward: String(chars[1...]))
        }
        return false
    }

    private static func unit(_ chars: [Character], _ i: Int) -> (String, Int)? {
        if i + 1 < chars.count, let k = inverse[String(chars[i...(i + 1)])] { return (k, 2) }
        return inverse[String(chars[i])].map { ($0, 1) }
    }
}
