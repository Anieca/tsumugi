import XCTest
@testable import TsumugiTypo

final class UnigramTokenizerTests: XCTestCase {
    private func tokenizer(_ vocab: [(String, Double)]) throws -> UnigramTokenizer {
        var all: [(String, Double)] = [("<unk>", 0), ("<s>", 0), ("</s>", 0), ("<pad>", 0)]
        all += (0..<256).map { (String(format: "<0x%02X>", $0), 0) }
        all += vocab
        let json: [String: Any] = ["model": ["type": "Unigram", "unk_id": 0, "byte_fallback": true,
                                             "vocab": all.map { [$0.0, $0.1] as [Any] }]]
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("unigram-\(UUID().uuidString).json")
        try JSONSerialization.data(withJSONObject: json).write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        return try UnigramTokenizer(url: url)
    }

    func testPicksBestSegmentation() throws {
        let t = try tokenizer([("今日", -2), ("今", -3), ("日", -3), ("は", -1)])
        let tokens = t.encode("今日は")
        XCTAssertEqual(tokens.map(\.scalarRange), [0..<2, 2..<3])
        XCTAssertEqual(tokens.map(\.id), [260, 263])
    }

    func testUnknownCharacterFallsBackToBytes() throws {
        let t = try tokenizer([("あ", -1)])
        let tokens = t.encode("あ𠮷")
        let byteTokenOffset = 4
        XCTAssertEqual(tokens.map(\.id), [260] + "𠮷".utf8.map { byteTokenOffset + Int($0) })
        XCTAssertEqual(tokens.dropFirst().map(\.scalarRange), Array(repeating: 1..<2, count: 4))
    }

    func testSpaceBecomesMetaspace() throws {
        let t = try tokenizer([("a", -1), ("\u{2581}b", -1), ("b", -5), ("\u{2581}", -5)])
        XCTAssertEqual(t.encode("a b").map(\.scalarRange), [0..<1, 1..<3])
    }
}
