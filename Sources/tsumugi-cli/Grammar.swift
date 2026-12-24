import Foundation
import TsumugiCore
import TsumugiLLM
import TsumugiTypo

enum GrammarEval {
    static func run(path: String, model: ZenzModel, inject: Bool, detector: TypoDetector? = nil, union: Bool = false) throws {
        let checker = GrammarChecker(scorer: model)
        if let detector { checker.suspectCharacterRanges = { detector.detect($0).map(\.characterRange) } }
        checker.alsoSuspectUnlikelyTokens = union
        let plantOnly = ProcessInfo.processInfo.environment["TSUMUGI_PLANT_ONLY"] == "1"
        let lines = try String(contentsOfFile: path, encoding: .utf8).split(separator: "\n").map(String.init)
        func f(_ v: Float) -> String { String(format: "%.2f", v) }
        var seed: UInt64 = 42
        func rand(_ n: Int) -> Int { seed = seed &* 6364136223846793005 &+ 1442695040888963407; return Int((seed >> 33) % UInt64(n)) }
        var left = ""
        var ms: [Double] = []
        for (n, line) in lines.enumerated() {
            defer { left = String((left + line + "\n").suffix(200)) }
            if plantOnly {
                if line.count >= 8 { for (label, wrong, note) in plantOneSlipPerKind(Array(line), rand: rand) { print("planted\t\(n + 1)\t\(label)\t\(note)\t\(wrong)") } }
                continue
            }
            let t0 = Date()
            let found = checker.candidates(left + line + "\n")
            ms.append(Date().timeIntervalSince(t0) * 1000)
            for c in found where c.correction.gain >= 2 {
                print("clean\t\(n + 1)\t\(c.kind.rawValue)\t\(f(c.correction.gain))\t\(c.correction.from)→\(c.correction.to)")
            }
            guard inject else { continue }
            let chars = Array(line)
            guard chars.count >= 8 else { continue }
            for (label, wrong, note) in plantOneSlipPerKind(chars, rand: rand) {
                let text = left + wrong + "\n"
                let found = checker.candidates(text).filter { $0.correction.gain >= 3 }
                if found.isEmpty { print("inject\t\(n + 1)\t\(label)\t\(note)\t-\t-\tnone"); continue }
                for best in found {
                    let fixed = String(text.dropLast(best.correction.tail.count)) + best.correction.fixedTail
                    print("inject\t\(n + 1)\t\(label)\t\(note)\t\(best.kind.rawValue)\t\(f(best.correction.gain))\t\(fixed == left + line + "\n" ? "ok" : "ng")\t\(best.correction.from)→\(best.correction.to)")
                }
            }
        }
        let sorted = ms.sorted()
        if !sorted.isEmpty {
            FileHandle.standardError.write("時間 (ms): 中央 \(Int(sorted[sorted.count / 2]))  90% \(Int(sorted[sorted.count * 9 / 10]))  最大 \(Int(sorted.last!))\n".data(using: .utf8)!)
        }
    }

    private static let particles: [Character] = ["を", "が", "に", "は", "で", "と", "も", "の"]
    private static let swaps: [Character: [Character]] = ["を": ["が", "に"], "が": ["を"], "に": ["を", "で"], "で": ["に", "を"]]

    private static func isHira(_ c: Character) -> Bool { c.unicodeScalars.first.map { (0x3041...0x3096).contains($0.value) } ?? false }
    private static func isContent(_ c: Character) -> Bool {
        c.unicodeScalars.first.map { (0x4E00...0x9FFF).contains($0.value) || (0x30A1...0x30FA).contains($0.value) || $0.isASCII && c.isLetter } ?? false
    }

    static func plantOneSlipPerKind(_ s: [Character], rand: (Int) -> Int) -> [(kind: String, sentence: String, note: String)] {
        var out: [(kind: String, sentence: String, note: String)] = []
        func make(_ range: Range<Int>, _ rep: String) -> String { String(s[..<range.lowerBound]) + rep + String(s[range.upperBound...]) }
        let particlesBetweenWords = s.indices.filter { $0 > 0 && $0 < s.count - 1 && particles.contains(s[$0]) && isContent(s[$0 - 1]) && isContent(s[$0 + 1]) }
        if !particlesBetweenWords.isEmpty {
            let i = particlesBetweenWords[rand(particlesBetweenWords.count)]
            out.append(("dup-particle", make(i..<i, String(s[i])), "\(s[i])\(s[i])"))
        }
        let sw = particlesBetweenWords.filter { swaps[s[$0]] != nil }
        if !sw.isEmpty {
            let i = sw[rand(sw.count)]
            let to = swaps[s[i]]![rand(swaps[s[i]]!.count)]
            out.append(("swap-particle", make(i..<(i + 1), String(to)), "\(s[i])→\(to)"))
        }
        let middlesOfHiraganaRuns = s.indices.filter { $0 > 0 && $0 < s.count - 1 && isHira(s[$0]) && isHira(s[$0 - 1]) && isHira(s[$0 + 1]) && s[$0] != s[$0 - 1] && s[$0] != s[$0 + 1] }
        if !middlesOfHiraganaRuns.isEmpty {
            let i = middlesOfHiraganaRuns[rand(middlesOfHiraganaRuns.count)]
            out.append(("drop", make(i..<(i + 1), ""), "\(s[i - 1])[\(s[i])]\(s[i + 1])"))
        }
        if s.count > 6 {
            let repeatLengths = 2...4
            let n = repeatLengths.lowerBound + rand(repeatLengths.count)
            let i = rand(s.count - n)
            let chunk = String(s[i..<(i + n)])
            if chunk.allSatisfy({ isHira($0) || isContent($0) }) { out.append(("repeat", make(i..<i, chunk), chunk + chunk)) }
        }
        return out
    }
}
