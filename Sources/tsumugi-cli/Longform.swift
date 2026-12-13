import Foundation
import TsumugiCore

enum Longform {
    struct Row: Decodable {
        let prefix, target, reading, skip: String
    }

    struct Attempt: Encodable {
        var first = ""
        var keys = 0, moves = 0, choices = 0, resizes = 0
        var status = ""
    }

    static func correct(_ session: Session, target: String, attempt: inout Attempt) -> Bool {
        var i = 0
        while i < target.count {
            var view = session.view
            if view.markedText == target { return true }
            guard view.focus == i, i < view.segments.count else { return false }
            let prefix = view.segments.prefix(i).joined()
            guard target.hasPrefix(prefix) else { return false }
            let rest = target.dropFirst(prefix.count)
            if !rest.hasPrefix(view.segments[i]) {
                var matched = false
                for step in 0...4 {
                    if step > 0 {
                        session.handle(step == 1 ? .shiftLeft : .shiftRight)
                        attempt.resizes += 1
                        view = session.view
                    }
                    guard view.focus == i else { return false }
                    let options = view.candidates.prefix(20).map { $0.replacingOccurrences(of: "␣", with: " ") }
                    guard let index = options.firstIndex(where: { !$0.isEmpty && rest.hasPrefix($0) }) else { continue }
                    for _ in 0..<index { session.handle(.space) }
                    attempt.choices += index
                    matched = true
                    break
                }
                if !matched { return false }
            }
            view = session.view
            if view.markedText == target { return true }
            guard view.focus == i, i + 1 < view.segments.count,
                  target.hasPrefix(view.segments.prefix(i + 1).joined()) else { return false }
            session.handle(.right)
            attempt.moves += 1
            i += 1
        }
        return false
    }

    static func run(dictionary: SystemDictionary, neural: NeuralAssist?, learn: Bool) throws {
        let rows = try JSONDecoder().decode([Row].self, from: FileHandle.standardInput.readDataToEndOfFile())
        let user = UserModel(fileURL: nil)
        user.isPaused = !learn
        var clock = 1_700_000_000.0
        user.now = { clock }
        let converter = Converter(dictionary: dictionary, userModel: user)
        let session = Session(converter: converter, userModel: user, neural: neural)
        session.mixed = MixedSegmenter(converter: converter, lexicon: LatinLexicon(fileURL: nil))
        session.autoSpacing = true
        session.predictionEnabled = false
        session.runsNeuralInline = true
        var context = "", committed = ""
        session.contextProvider = { context }
        session.onCommit = { committed += $0 }
        var attempts = [Attempt]()
        for row in rows {
            context = String((context + row.prefix).suffix(300))
            defer { context = String((context + row.target).suffix(300)) }
            var attempt = Attempt()
            defer { attempts.append(attempt) }
            if !row.skip.isEmpty { attempt.status = row.skip; continue }
            let keys = Romaji.keys(for: row.reading)
            guard !keys.isEmpty, keys.allSatisfy(\.isASCII) else { attempt.status = "unsupported"; continue }
            if !row.reading.contains(where: \.isASCII) {
                var composer = Composer()
                for key in keys { composer.input(key) }
                composer.flush()
                if composer.kana != row.reading { attempt.status = "roundtrip"; continue }
            }
            clock += 1
            committed = ""
            for key in keys { session.handle(.char(key)) }
            attempt.keys = keys.count
            session.handle(.space)
            attempt.first = session.view.markedText
            let automatic = attempt.first == row.target
            if automatic || correct(session, target: row.target, attempt: &attempt) {
                session.handle(.enter)
                guard committed == row.target else { throw NSError(domain: "Unexpected commit", code: 1) }
                attempt.status = automatic ? "auto" : "selected"
            } else {
                session.handle(.escape)
                if session.isComposing { session.handle(.escape) }
                guard !session.isComposing else { throw NSError(domain: "Cannot cancel", code: 1) }
                attempt.status = "unresolved"
            }
        }
        FileHandle.standardOutput.write(try JSONEncoder().encode(attempts))
    }
}
