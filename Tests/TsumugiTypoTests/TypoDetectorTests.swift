import XCTest
@testable import TsumugiTypo

final class TypoDetectorTests: XCTestCase {
    private typealias Token = UnigramTokenizer.Token

    private func judgement(_ label: TypoDetector.Label) -> TypoDetector.Judgement {
        TypoDetector.Judgement(label: label, probability: 0.9, okProbability: 0.1)
    }

    func testFindingRangesCountCharactersNotScalars() {
        let text = "👍🏽あい"
        let tokens = [Token(id: 0, scalarRange: 0..<2), Token(id: 1, scalarRange: 2..<4)]
        let found = TypoDetector.findings(tokens, in: text) { _ in judgement(.substitutedCharacter) }
        XCTAssertEqual(found.map(\.characterRange), [0..<1, 1..<3])
        XCTAssertEqual(found.map(\.text), ["👍🏽", "あい"])
    }

    func testTokenInsideOneCharacterCoversThatCharacter() {
        let found = TypoDetector.findings([Token(id: 0, scalarRange: 0..<1)], in: "👍🏽") { _ in judgement(.extraCharacter) }
        XCTAssertEqual(found.map(\.characterRange), [0..<1])
    }

    func testOnlyNonOKTokensAreReported() {
        let tokens = [Token(id: 0, scalarRange: 0..<1), Token(id: 1, scalarRange: 1..<2)]
        let found = TypoDetector.findings(tokens, in: "あい") { $0 == 1 ? judgement(.missingCharacter) : nil }
        XCTAssertEqual(found.map(\.characterRange), [1..<2])
        XCTAssertEqual(found.map(\.label), [.missingCharacter])
    }

    func testByteTokensOfOneCharacterGiveOneFinding() {
        let bytes = (0..<4).map { Token(id: $0, scalarRange: 1..<2) }
        let labels: [TypoDetector.Label] = [.sameReadingKanji, .substitutedCharacter, .substitutedCharacter, .swappedNeighbors]
        let found = TypoDetector.findings([Token(id: 9, scalarRange: 0..<1)] + bytes, in: "あ𠮷") { i in
            i == 0 ? nil : judgement(labels[i - 1])
        }
        XCTAssertEqual(found.map(\.characterRange), [1..<2])
        XCTAssertEqual(found.map(\.label), [.sameReadingKanji])
    }

    func testFirstNonOKByteTokenOfACharacterIsReported() {
        let bytes = (0..<4).map { Token(id: $0, scalarRange: 0..<1) }
        let found = TypoDetector.findings(bytes, in: "𠮷") { i in i < 2 ? nil : judgement(i == 2 ? .repeatedSequence : .others) }
        XCTAssertEqual(found.map(\.label), [.repeatedSequence])
    }
}
