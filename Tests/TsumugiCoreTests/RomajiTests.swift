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
        XCTAssertEqual(type("konnichiha").kana, "こんいちは")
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
        XCTAssertEqual(type("50%").kana, "50%")
    }

    func testBackspaceReturnsStrayLetterToPending() {
        var c = type("ds")
        XCTAssertEqual(c.kana, "d")
        c.backspace()
        XCTAssertEqual(c.pending, "d")
        c.input("e")
        XCTAssertEqual(c.kana, "で")
        XCTAssertEqual(c.pending, "")
        var c2 = type("dsa")
        XCTAssertEqual(c2.kana, "dさ")
        c2.backspace()
        c2.input("o")
        XCTAssertEqual(c2.kana, "ど")
        XCTAssertEqual(type("dse").kana, "dせ")
        var c3 = type("Apple")
        c3.backspace()
        c3.input("a")
        XCTAssertEqual(c3.kana, "Appla")
    }

    func testNumericSeparatorsTrackBothNeighbors() {
        for (mark, punctuation) in [("/", "・"), (".", "。"), (",", "、"), ("-", "ー"), (":", "：")] {
            var c = type("6" + mark + "8")
            XCTAssertEqual(c.kana, c.raw)
            c.backspace()
            XCTAssertEqual(c.kana, "6" + punctuation)
            c.input("7")
            XCTAssertEqual(c.kana, "6" + mark + "7")
            XCTAssertEqual(type("ka" + mark + "8").kana, "か" + punctuation + "8")
            XCTAssertEqual(type("6" + mark + "ki").kana, "6" + punctuation + "き")
        }
        var direct = Composer()
        direct.direct = true
        for key in "6/8" { direct.input(key) }
        direct.backspace()
        XCTAssertEqual(direct.kana, "6/")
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
        var c = type("kya")
        c.backspace()
        XCTAssertEqual(c.kana, "き")
        XCTAssertEqual(c.raw, "ki")
    }

    func testBackspaceKeepsLatinOrder() {
        var c = type("dsA")
        c.backspace()
        c.backspace()
        c.input("a")
        XCTAssertEqual(c.kana, "だ")
        var d = type("ds")
        d.direct = true
        d.input("x")
        d.backspace()
        d.backspace()
        d.input("a")
        XCTAssertEqual(d.kana + d.pending, "da")
    }

    func testKeysPreferShortestSpellingOutsideCLXQRows() {
        XCTAssertEqual(Romaji.keys(for: "し"), "si")
        XCTAssertEqual(Romaji.keys(for: "ちゃ"), "tya")
        XCTAssertEqual(Romaji.keys(for: "か"), "ka")
        XCTAssertEqual(Romaji.keys(for: "ぁ"), "la")
        XCTAssertEqual(Romaji.keys(for: "ん"), "nn")
    }

    func testKanaScriptConversionRoundTrips() {
        XCTAssertEqual("きゃっと".katakana, "キャット")
        XCTAssertEqual("キャット".hiragana, "きゃっと")
        XCTAssertEqual("abcー".katakana, "abcー")
    }
}
