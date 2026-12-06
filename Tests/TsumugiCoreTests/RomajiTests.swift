import XCTest
@testable import TsumugiCore

final class RomajiTests: XCTestCase {
    private func type(_ s: String) -> Composer {
        var c = Composer()
        for ch in s { c.input(ch) }
        return c
    }

    func testBasic() {
        XCTAssertEqual(type("konnnichiha").kana, "こんにちは")
        XCTAssertEqual(type("konnichiha").kana, "こんいちは") // "nn" は「ん」(標準的なローマ字入力と同じ)
        XCTAssertEqual(type("kyouhaiitenkidesune").kana, "きょうはいいてんきですね")
        XCTAssertEqual(type("gakkou").kana, "がっこう")
        var shinbun = type("sinbun")
        shinbun.flush()
        XCTAssertEqual(shinbun.kana, "しんぶん")
        XCTAssertEqual(type("shinnyuu").kana, "しんゆう")
        XCTAssertEqual(type("ko-hi-").kana, "こーひー")
        XCTAssertEqual(type("sou,desu.").kana, "そう、です。")
        XCTAssertEqual(type("tyotto").kana, "ちょっと")
        XCTAssertEqual(type("fairu").kana, "ふぁいる")
        XCTAssertEqual(type("xtu").kana, "っ")
        XCTAssertEqual(type("(kakko)").kana, "（かっこ）")
        XCTAssertEqual(type("#:;@\"{}|\\").kana, "＃：；＠”｛｝｜＼")
        XCTAssertEqual(type("50%").kana, "50%") // 数字と % は半角のまま
    }

    func testBackspaceReturnsStrayLetterToPending() {
        var c = type("ds")
        XCTAssertEqual(c.kana, "d")
        c.backspace()
        XCTAssertEqual(c.pending, "d")
        c.input("e")
        XCTAssertEqual(c.kana, "で")
        XCTAssertEqual(c.pending, "")
        // かなを消した場合も同じ
        var c2 = type("dsa")
        XCTAssertEqual(c2.kana, "dさ")
        c2.backspace()
        c2.input("o")
        XCTAssertEqual(c2.kana, "ど")
        // 消さずに続けたときは従来どおり
        XCTAssertEqual(type("dse").kana, "dせ")
        // 大文字で始めた英字入力は巻き戻さない
        var c3 = type("Apple")
        c3.backspace()
        c3.input("a")
        XCTAssertEqual(c3.kana, "Appla")
    }

    func testPending() {
        var c = type("kan")
        XCTAssertEqual(c.kana, "か")
        XCTAssertEqual(c.pending, "n")
        c.flush()
        XCTAssertEqual(c.kana, "かん")
        c = type("sh")
        XCTAssertEqual(c.kana, "")
        XCTAssertEqual(c.pending, "sh")
    }

    func testLiteralsAndBackspace() {
        XCTAssertEqual(type("2026nen").kana + type("2026nen").pending, "2026ねn")
        var c = type("kya")
        XCTAssertEqual(c.kana, "きゃ")
        c.backspace()
        XCTAssertEqual(c.kana, "き")
        c.backspace()
        XCTAssertTrue(c.isEmpty)
        XCTAssertEqual(type("Apple").kana, "Apple")
        XCTAssertEqual(type("iPhone").kana, "いPhone")
        XCTAssertEqual(type("kaigi").raw, "kaigi")
    }

    func testBackspaceRetypesRaw() {
        // 1 字消したかなは、英数キーでもふつうに打った形になる
        var c = type("kya")
        c.backspace()
        XCTAssertEqual(c.kana, "き")
        XCTAssertEqual(c.raw, "ki")
    }

    func testBackspaceKeepsLatinOrder() {
        // 大文字ではじめた英字を消し終えたら英字入力を終え、残った英字は打ちかけに戻る
        var c = type("dsA")
        c.backspace()
        c.backspace()
        c.input("a")
        XCTAssertEqual(c.kana, "だ")
        // 英数の直接入力の間は戻さない (あとから打った英字が前に入らない)
        var d = type("ds")
        d.direct = true
        d.input("x")
        d.backspace()
        d.backspace()
        d.input("a")
        XCTAssertEqual(d.kana + d.pending, "da")
    }
}
