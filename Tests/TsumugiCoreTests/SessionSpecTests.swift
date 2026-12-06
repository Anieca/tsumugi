import XCTest
@testable import TsumugiCore

/// Lean のモデル (spec/TsumugiSpec/Session.lean) と Session の実装を突き合わせる。
/// 変換の結果は辞書と学習に依るので、読みの上で見える振る舞いだけを比べる: 状態、見えている文節の読み、
/// キーを受け取ったか、確定した読み。期待値は `make spec` で spec/vectors/session.json に書き出す。
final class SessionSpecTests: XCTestCase {
    struct Vectors: Decodable {
        struct Case: Decodable {
            var ops: [String]
            /// [状態, 見えている読み, 受け取ったか, 確定した読み (なければ null)]
            var states: [[Value]]
        }
        var cases: [Case]
    }

    enum Value: Decodable, Equatable, CustomStringConvertible {
        case text(String), flag(Bool), none
        init(from decoder: Decoder) throws {
            let c = try decoder.singleValueContainer()
            if c.decodeNil() { self = .none } else if let b = try? c.decode(Bool.self) { self = .flag(b) } else { self = .text(try c.decode(String.self)) }
        }
        var description: String {
            switch self {
            case .text(let s): return "\"\(s)\""
            case .flag(let b): return "\(b)"
            case .none: return "null"
            }
        }
    }

    static let keys: [String: Key] = [
        "<space>": .space, "<s-space>": .shiftSpace, "<enter>": .enter, "<bs>": .backspace, "<esc>": .escape,
        "<tab>": .tab, "<left>": .left, "<right>": .right, "<up>": .up, "<down>": .down,
        "<s-left>": .shiftLeft, "<s-right>": .shiftRight, "<hira>": .hiragana, "<kata>": .katakana, "<latin>": .latin,
    ]

    func testSessionMatchesModel() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let dict = try XCTUnwrap(try? SystemDictionary(url: root.appendingPathComponent("build/system.dict")), "build/system.dict がありません")
        let data = try Data(contentsOf: root.appendingPathComponent("spec/vectors/session.json"))
        let vectors = try JSONDecoder().decode(Vectors.self, from: data)
        var failures = 0
        for (n, t) in vectors.cases.enumerated() {
            let user = UserModel(fileURL: nil)
            let session = Session(converter: Converter(dictionary: dict, userModel: user), userModel: user)
            session.predictionEnabled = false
            var committed = false
            session.onCommit = { _ in committed = true }
            for (i, op) in t.ops.enumerated() {
                committed = false
                var handled = true
                switch op {
                case "<direct>": session.setDirectInput(true)
                case "<kana>": session.setDirectInput(false)
                case "<commit-all>": session.commitAll()
                default: handled = session.handle(Self.keys[op] ?? .char(Character(op)))
                }
                let v = session.specView
                let got: [Value] = [.text(v.mode), .text(v.reading), .flag(handled), committed ? .text(session.lastCommittedReading) : .none]
                if got != t.states[i] {
                    failures += 1
                    XCTFail("#\(n) \(t.ops[...i].joined(separator: " ")): Swift \(got) / Lean \(t.states[i])")
                    break
                }
            }
            if failures >= 10 { break }
        }
    }
}
