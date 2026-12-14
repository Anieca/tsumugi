import XCTest
@testable import TsumugiCore

final class ObservationTests: XCTestCase {
    func testPrivacyAndErasure() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let log = WritingLog(directory: dir, excludedApps: ["private"])
        defer { log.eraseAll() }
        XCTAssertNil(log.observation(app: "test"))
        log.isEnabled = true
        XCTAssertNil(log.observation(app: "private"))
        XCTAssertNil(log.observation(app: nil))
        log.flush()
        XCTAssertEqual(log.size, 0)
        let o = try XCTUnwrap(log.observation(app: "test"))
        o.commit("非公開の例", length: 5)
        o.correction()
        let result = o.application()
        log.flush()
        let file = try XCTUnwrap(FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil).first)
        let json = try String(contentsOf: file, encoding: .utf8)
        XCTAssertFalse(json.contains("非公開"))
        XCTAssertTrue(json.contains("fix.tab"))
        o.commit("例", length: 1)
        log.eraseAll()
        result(.failure)
        o.end(.left)
        log.flush()
        XCTAssertEqual(log.size, 0)
    }

    func testRedrawAndApplication() {
        var counts = Counts()
        let o = InputObservation(app: "test", valid: { true }) { _, c in counts.merge(c, uniquingKeysWith: +) }
        let g = Ghost(text: "仮名", reading: "かな", source: .neural)
        o.show(g)
        o.progress("か", pending: "n", visible: g)
        o.show(g, prefix: 1)
        o.progress("かな", pending: "", visible: nil)
        o.show(g)
        o.end(.left)
        o.end(.left)
        XCTAssertEqual(counts["ghost.shown"], 2)
        XCTAssertEqual(counts["ghost.typed"], 1)
        XCTAssertEqual(counts["ghost.left"], 1)
        o.correction()
        let first = o.application()
        o.correction()
        let second = o.application()
        second(.failure)
        first(.unknown)
        second(.success)
        XCTAssertEqual(counts["fix.tab"], 2)
        XCTAssertEqual(counts["apply.failure"], 1)
        XCTAssertEqual(counts["apply.unknown"], 1)
        XCTAssertNil(counts["apply.success"])
    }
}
