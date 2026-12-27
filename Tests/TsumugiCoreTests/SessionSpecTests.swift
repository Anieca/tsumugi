import XCTest
@testable import TsumugiCore

final class SessionSpecTests: XCTestCase {
    struct Vectors: Decodable {
        struct Case: Decodable {
            var ops: [String]
            var states: [Observation]
        }
        var cases: [Case]
    }

    struct Observation: Decodable, Equatable, CustomStringConvertible {
        var mode: String
        var visibleReading: String
        var handled: Bool
        var committedReading: String?

        init(mode: String, visibleReading: String, handled: Bool, committedReading: String?) {
            self.mode = mode
            self.visibleReading = visibleReading
            self.handled = handled
            self.committedReading = committedReading
        }

        init(from decoder: Decoder) throws {
            var c = try decoder.unkeyedContainer()
            mode = try c.decode(String.self)
            visibleReading = try c.decode(String.self)
            handled = try c.decode(Bool.self)
            committedReading = try c.decodeNil() ? nil : c.decode(String.self)
            guard c.isAtEnd else {
                throw DecodingError.dataCorruptedError(in: c, debugDescription: "状態は [状態, 見えている読み, 受け取ったか, 確定した読み] の 4 要素")
            }
        }

        var description: String {
            "[\"\(mode)\", \"\(visibleReading)\", \(handled), \(committedReading.map { "\"\($0)\"" } ?? "null")]"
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
        let data = try XCTUnwrap(try? Data(contentsOf: root.appendingPathComponent("spec/vectors/session.json")), "spec/vectors/session.json がありません (`make spec` で書き出す)")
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
                let got = Observation(mode: v.mode, visibleReading: v.reading, handled: handled, committedReading: committed ? session.lastCommittedReading : nil)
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
