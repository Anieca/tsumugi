import XCTest
@testable import TsumugiCore

final class UserModelTests: XCTestCase {
    private var clock = 1_000_000.0

    private func model(fileURL: URL? = nil) -> UserModel {
        let user = UserModel(fileURL: fileURL)
        user.now = { [unowned self] in self.clock }
        return user
    }

    private func temporaryURL() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("tsumugi-test-\(UUID().uuidString).json")
    }

    func testFileWrittenBeforeRenameKeepsItsReadingStreams() throws {
        let url = temporaryURL()
        defer { try? FileManager.default.removeItem(at: url) }
        let old = #"{"version":1,"words":{},"phrases":{},"nexts":{},"log":["ありがとうございます"]}"#
        try Data(old.utf8).write(to: url)
        let user = model(fileURL: url)
        XCTAssertEqual(user.habit(after: "ありがとうござい")?.nextKanaShares, ["ま": 1])
        user.recordReading("よろしくおねがいします", continuesPreviousCommit: false)
        user.saveNow()
        let saved = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        XCTAssertEqual(saved["log"] as? [String], ["ありがとうございます", "よろしくおねがいします"])
        XCTAssertNil(saved["readingStreams"])
    }

    func testChosenWordAlwaysRanksAboveTheFirstCandidate() {
        let user = model()
        for reading in ["え", "かき", "こうせい", "ありがとうございます"] {
            user.learnChoice(reading: reading, surface: "語", lid: 1851, rid: 1851, cost: 9000, firstCandidateCost: 4000)
            let learned = user.learnedWords(reading: reading)
            XCTAssertEqual(learned.first?.word.cost, 4000)
            XCTAssertLessThan(learned.first?.effectiveCost ?? .max, 4000, reading)
        }
    }

    func testShortReadingsGetLessBonusAndOneCharacterGetsNone() {
        let user = model()
        let readings = ["え", "かき", "かえる", "こうせい", "ありがとう"]
        for reading in readings {
            user.learnChoice(reading: reading, surface: "語", lid: 1851, rid: 1851, cost: 5000, firstCandidateCost: 5000)
        }
        let effective = readings.map { user.learnedWords(reading: $0)[0].effectiveCost }
        XCTAssertEqual(effective[0], 5000 - 50)
        XCTAssertGreaterThan(effective[0], effective[1])
        XCTAssertGreaterThan(effective[1], effective[2])
        XCTAssertGreaterThan(effective[2], effective[3])
        XCTAssertEqual(effective[3], effective[4])
    }

    func testTieGoesToTheMoreRecentlyChosenWord() throws {
        let user = model()
        user.learnChoice(reading: "こうせい", surface: "校正", lid: 1851, rid: 1851, cost: 5000, firstCandidateCost: 5000)
        clock += 3600
        user.learnChoice(reading: "こうせい", surface: "構成", lid: 1851, rid: 1851, cost: 5000, firstCandidateCost: 5000)
        let costs = Dictionary(uniqueKeysWithValues: user.learnedWords(reading: "こうせい").map { ($0.word.surface, $0.effectiveCost) })
        XCTAssertLessThan(try XCTUnwrap(costs["構成"]), try XCTUnwrap(costs["校正"]))
    }

    func testOnlyMultiCharacterSurfacesAreProtectedFromCorrection() {
        let user = model()
        user.learnChoice(reading: "え", surface: "絵", lid: 1851, rid: 1851, cost: 3000, firstCandidateCost: 3000)
        user.learnChoice(reading: "こうせい", surface: "校正", lid: 1851, rid: 1851, cost: 3000, firstCandidateCost: 3000)
        XCTAssertEqual(user.learnedSurfaces, ["校正"])
    }

    func testSingleOccurrenceCountsOnlyWithALongMatch() {
        let user = model()
        user.recordReading("ありがとうございます", continuesPreviousCommit: false)
        XCTAssertEqual(user.habit(after: "ありがとうござい")?.nextKanaShares, ["ま": 1])
        XCTAssertNil(user.habit(after: "ほんとうござい"))
        user.recordReading("ありがとうございます", continuesPreviousCommit: false)
        XCTAssertEqual(user.habit(after: "ほんとうござい")?.nextKanaShares, ["ま": 1])
        XCTAssertEqual((3...5).map { UserModel.occurrencesNeeded(matchLength: $0) }, [2, 2, 2])
        XCTAssertEqual((6...UserModel.maxHabitOrder).map { UserModel.occurrencesNeeded(matchLength: $0) }, [1, 1, 1])
    }

    func testLongerMatchWinsOverMoreFrequentShortMatch() {
        let user = model()
        for _ in 0..<3 { user.recordReading("さしすてとなにの", continuesPreviousCommit: false) }
        user.recordReading("たちつてとなにぬ", continuesPreviousCommit: false)
        XCTAssertEqual(user.habit(after: "たちつてとなに")?.nextKanaShares, ["ぬ": 1])
        XCTAssertEqual(user.habit(after: "やまてとなに")?.nextKanaShares, ["の": 0.75, "ぬ": 0.25])
    }
}
