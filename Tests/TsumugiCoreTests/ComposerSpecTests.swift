import XCTest
@testable import TsumugiCore

/// Lean のモデル (spec/) と Composer の実装を突き合わせる。
/// 期待値は `make spec` で spec/vectors/composer.json に書き出す。モデルの性質は spec/TsumugiSpec/Proofs.lean で証明している。
final class ComposerSpecTests: XCTestCase {
    struct Vectors: Decodable {
        struct Case: Decodable {
            var ops: [String]
            var states: [[String]]
        }
        var table: [String: String]
        var cases: [Case]
    }

    static let vectors: Vectors? = {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("spec/vectors/composer.json")
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(Vectors.self, from: data)
    }()

    func testTableMatchesModel() throws {
        let v = try XCTUnwrap(Self.vectors, "spec/vectors/composer.json を読めません")
        XCTAssertEqual(RomajiTable.table, v.table)
    }

    func testComposerMatchesModel() throws {
        let v = try XCTUnwrap(Self.vectors, "spec/vectors/composer.json を読めません")
        var failures = 0
        for (n, t) in v.cases.enumerated() {
            var c = Composer()
            for (i, op) in t.ops.enumerated() {
                switch op {
                case "<bs>": c.backspace()
                case "<flush>": c.flush()
                case "<direct>": c.direct = true
                case "<kana>": c.direct = false
                case "<clear>": c.clear()
                default: c.input(Character(op))
                }
                let got = [c.kana, c.pending, c.raw]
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
