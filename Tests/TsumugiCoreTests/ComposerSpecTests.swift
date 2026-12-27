import XCTest
@testable import TsumugiCore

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
        let v = try XCTUnwrap(Self.vectors, "spec/vectors/composer.json を読めません (`make spec` で書き出す)")
        XCTAssertEqual(RomajiTable.table, v.table)
    }

    func testComposerMatchesModel() throws {
        let v = try XCTUnwrap(Self.vectors, "spec/vectors/composer.json を読めません (`make spec` で書き出す)")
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
