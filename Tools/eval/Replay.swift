import Foundation

@main
struct Replay {
    struct Frame: Encodable {
        let key: String
        let handled: Bool?
        let composing: Bool
        let segments: [String]
        let focus: Int?
        let candidates: [String]
        let candidateIndex: Int
        let ghost: String?
        let ghostSource: String?
        let learnedWords: Int
        let phrases: Int
        let latinWords: Int
        let commits: [String]
    }

    static let keys: [String: Key] = [
        "<space>": .space, "<s-space>": .shiftSpace, "<bs>": .backspace, "<enter>": .enter,
        "<esc>": .escape, "<tab>": .tab, "<up>": .up, "<down>": .down, "<left>": .left,
        "<right>": .right, "<s-left>": .shiftLeft, "<s-right>": .shiftRight,
        "<hira>": .hiragana, "<kata>": .katakana, "<latin>": .latin
    ]

    static func main() throws {
        let dictionary = try SystemDictionary(url: URL(fileURLWithPath: "build/system.dict"))
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        while let line = readLine() {
            let fields = line.components(separatedBy: "\t")
            let user = UserModel(fileURL: nil)
            user.now = { 1_000_000 }
            let lexicon = LatinLexicon(fileURL: nil)
            for word in fields[0].split(separator: ",") { lexicon.learn(String(word), weight: 2) }
            let converter = Converter(dictionary: dictionary, userModel: user)
            let session = Session(converter: converter, userModel: user)
            session.mixed = MixedSegmenter(converter: converter, lexicon: lexicon)
            session.autoSpacing = fields[1] == "1"
            var commits: [String] = []
            session.onCommit = { commits.append($0) }
            var frames: [Frame] = []
            func step(_ token: String) {
                commits = []
                var handled: Bool?
                switch token {
                case "<direct>", "<kana>": session.setDirectInput(token == "<direct>")
                case "<commit-all>": session.commitAll()
                default:
                    precondition(keys[token] != nil || token.count == 1, token)
                    handled = session.handle(keys[token] ?? .char(token.first!))
                }
                let v = session.view
                let stats = user.stats
                frames.append(Frame(key: token, handled: handled, composing: session.isComposing,
                                    segments: v.segments, focus: v.focus, candidates: v.candidates,
                                    candidateIndex: v.candidateIndex, ghost: v.ghost?.text,
                                    ghostSource: v.ghost.map { String(describing: $0.source) },
                                    learnedWords: stats.words, phrases: stats.phrases, latinWords: lexicon.count,
                                    commits: commits))
            }
            for token in fields[2].components(separatedBy: " ") {
                if token.hasPrefix("<pick:") {
                    let want = token.dropFirst(6).dropLast()
                    let v = session.view
                    guard let i = v.candidates.firstIndex(where: { $0.filter { !"␣ ".contains($0) } == want })
                    else { fatalError("候補がない: \(line)") }
                    for _ in 0..<((i - v.candidateIndex + v.candidates.count) % v.candidates.count) { step("<space>") }
                } else if token.hasPrefix("<") && token.hasSuffix(">") {
                    step(token)
                } else {
                    for c in token { step(String(c)) }
                }
            }
            print(String(decoding: try encoder.encode(frames), as: UTF8.self))
        }
    }
}
