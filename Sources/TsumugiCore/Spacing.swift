public enum Spacing {
    static func isLatin(_ c: Character) -> Bool { c.isASCII && c.isLetter }
    static func isDigit(_ c: Character) -> Bool { c.isASCII && c.isNumber }
    static func isAlnum(_ c: Character) -> Bool { isLatin(c) || isDigit(c) }

    static func isJapanese(_ c: Character) -> Bool {
        guard c.unicodeScalars.count == 1, let v = c.unicodeScalars.first?.value else { return false }
        return (0x3041...0x3096).contains(v) || (0x30A1...0x30FA).contains(v) || v == 0x30FC
            || (0x4E00...0x9FFF).contains(v) || v == 0x3005
    }

    private static func separates(_ p: Character, _ n: Character, previous: Character?, outsideCode: Bool) -> Bool {
        if isJapanese(n) {
            if p == "`" { return outsideCode }
            if p == "%" { return previous.map(isDigit) == true }
            return isAlnum(p)
        }
        return isJapanese(p) && (n == "`" ? outsideCode : isAlnum(n))
    }

    public static func needsSpace(after before: String, before next: String, betweenWords: Bool = false) -> Bool {
        guard let p = before.last, let n = next.first else { return false }
        if betweenWords, isLatin(p), isLatin(n) { return true }
        let previous = before.dropLast().last
        // 外部: 入力先からは末尾しか得られないため、引用の内外を隣接文字から推定する。
        let outside = p == "`" ? previous.map { $0.isASCII && !$0.isWhitespace && $0 != "`" } == true : next.dropFirst().isEmpty
        return separates(p, n, previous: previous, outsideCode: outside)
    }

    struct Writer {
        private var previous: Character?
        private var last: Character?
        private var insideCode = false

        mutating func append(_ text: String, unspaced: Bool = false) -> String {
            var out = ""
            for c in text {
                if !unspaced, let p = last, separates(p, c, previous: previous, outsideCode: !insideCode) {
                    out.append(" ")
                }
                if c == "`" { insideCode.toggle() }
                (previous, last) = (last, c)
                out.append(c)
            }
            return out
        }
    }

    public static func spaced(_ text: String) -> String {
        var writer = Writer()
        return writer.append(text)
    }
}

public struct AutoSpacingHold {
    private var justDeleted = false

    public init() {}

    public mutating func deleted() { justDeleted = true }

    public mutating func takePermission() -> Bool {
        defer { justDeleted = false }
        return !justDeleted
    }
}
