import Foundation
import TsumugiCore

enum Quality {
    struct Sample: Decodable {
        let id: String
        let keys: String
    }

    static func run(dictionary: SystemDictionary, corpus: String) throws {
        let samples = try JSONDecoder().decode([Sample].self, from: FileHandle.standardInput.readDataToEndOfFile())
        var results = [String: String]()
        var times = [UInt64]()
        for round in 0...3 {
            for sample in samples {
                let user = UserModel(fileURL: nil)
                user.isPaused = true
                let converter = Converter(dictionary: dictionary, userModel: user)
                let session = Session(converter: converter, userModel: user, neural: nil)
                session.mixed = MixedSegmenter(converter: converter, lexicon: LatinLexicon(fileURL: nil))
                session.autoSpacing = true
                var output = ""
                session.onCommit = { output += $0 }
                for key in sample.keys {
                    let start = DispatchTime.now().uptimeNanoseconds
                    session.handle(.char(key))
                    if round > 0 { times.append(DispatchTime.now().uptimeNanoseconds - start) }
                }
                session.handle(.enter)
                if let previous = results[sample.id], output != previous {
                    throw NSError(domain: "Unstable result: " + sample.id, code: 1)
                }
                results[sample.id] = output
            }
        }
        let user = UserModel(fileURL: nil)
        var total = PredictionEval.Tally()
        var warmups = 0
        for doc in try PredictionEval.load(corpus) {
            let converter = Converter(dictionary: dictionary, userModel: user)
            let session = Session(converter: converter, userModel: user, neural: nil)
            session.runsNeuralInline = true
            let tally = PredictionEval().run(doc, session: session)
            if doc.name.hasPrefix("warmup-") { warmups += 1 } else { total.add(tally) }
        }
        times.sort()
        guard !times.isEmpty, total.baseKeys > 0, warmups > 0 else {
            throw NSError(domain: "Empty quality dataset", code: 1)
        }
        let report: [String: Any] = [
            "outputs": results, "strokes": times.count,
            "p95_ms": Double(times[(95 * times.count - 1) / 100]) / 1e6,
            "base": total.baseKeys, "keys": total.keys, "shown": total.shown,
            "wrong": total.wrong + total.wrongSurface, "misconverted": total.misconverted
        ]
        print(String(decoding: try JSONSerialization.data(withJSONObject: report, options: [.sortedKeys]), as: UTF8.self))
    }
}
