import Foundation
import TsumugiCore

struct PredictionEval {
    struct Doc {
        var name: String
        var chunks: [(surface: String, reading: String)]
    }

    struct Tally {
        var baseKeys = 0, keys = 0
        var shown = 0, accepted = 0, wrong = 0, wrongSurface = 0, small = 0
        var idleShown = 0, idleAccepted = 0
        var acceptedKana = 0
        var wrongWithUsefulHead = 0
        var ghostChecks = 0, ghostChecksWithoutGhost = 0
        var misconverted = 0, chunks = 0
        var worstMs = 0.0, totalMs = 0.0, strokes = 0

        mutating func add(_ o: Tally) {
            baseKeys += o.baseKeys; keys += o.keys
            shown += o.shown; accepted += o.accepted; wrong += o.wrong; wrongSurface += o.wrongSurface; small += o.small
            idleShown += o.idleShown; idleAccepted += o.idleAccepted
            acceptedKana += o.acceptedKana
            wrongWithUsefulHead += o.wrongWithUsefulHead; ghostChecks += o.ghostChecks; ghostChecksWithoutGhost += o.ghostChecksWithoutGhost
            misconverted += o.misconverted; chunks += o.chunks
            worstMs = max(worstMs, o.worstMs); totalMs += o.totalMs; strokes += o.strokes
        }

        var line: String {
            let saved = baseKeys == 0 ? 0 : 100 * Double(baseKeys - keys) / Double(baseKeys)
            let precision = shown == 0 ? 0 : 100 * Double(shown - wrong - wrongSurface) / Double(shown)
            let blankRate = ghostChecks == 0 ? 0 : 100 * Double(ghostChecksWithoutGhost) / Double(ghostChecks)
            return String(format: "打鍵 %4d → %4d (%5.1f%% 減)  提案 %3d 件: 採用 %3d / 小さい %2d / 読み違い %2d (頭は使える %2d) / 表記違い %2d (的中 %3.0f%%)  空振り %3.0f%%  確定直後 %d/%d  誤変換 %d/%d  %.0fms/鍵 (最悪 %.0f)",
                          baseKeys, keys, saved, shown, accepted, small, wrong, wrongWithUsefulHead, wrongSurface, precision,
                          blankRate, idleAccepted, idleShown, misconverted, chunks, strokes == 0 ? 0 : totalMs / Double(strokes), worstMs)
        }
    }

    static func load(_ path: String) throws -> [Doc] {
        var docs: [Doc] = []
        var cur: Doc?
        func close() { if let c = cur, !c.chunks.isEmpty { docs.append(c) }; cur = nil }
        for raw in try String(contentsOfFile: path, encoding: .utf8).split(separator: "\n", omittingEmptySubsequences: false) {
            let line = String(raw)
            if line.isEmpty { close(); continue }
            if line.hasPrefix("#") {
                close()
                cur = Doc(name: String(line.dropFirst(2)), chunks: [])
                continue
            }
            let cols = line.components(separatedBy: "\t")
            guard cols.count == 2 else { continue }
            if cur == nil { cur = Doc(name: "doc\(docs.count + 1)", chunks: []) }
            cur!.chunks.append((cols[0], cols[1]))
        }
        close()
        return docs
    }

    var minKeysSavedToAccept = 3
    var verbose = false

    func run(_ doc: Doc, session: Session) -> Tally {
        var t = Tally()
        let reading = Array(doc.chunks.map(\.reading).joined())
        let surface = Array(doc.chunks.map(\.surface).joined())
        var rEnds: [Int] = [], sEnds: [Int] = []
        for c in doc.chunks {
            rEnds.append((rEnds.last ?? 0) + c.reading.count)
            sEnds.append((sEnds.last ?? 0) + c.surface.count)
        }
        t.baseKeys = doc.chunks.reduce(0) { $0 + Romaji.keys(for: $1.reading).count + 1 }
        t.chunks = doc.chunks.count
        var committed = ""
        session.onCommit = { committed += $0 }
        session.resetContext()

        var readingStart = 0, surfaceStart = 0
        var lastGhost: Ghost?

        func press(_ key: Key) {
            let t0 = DispatchTime.now().uptimeNanoseconds
            session.handle(key)
            let ms = Double(DispatchTime.now().uptimeNanoseconds - t0) / 1e6
            t.keys += 1; t.strokes += 1; t.totalMs += ms; t.worstMs = max(t.worstMs, ms)
        }

        func acceptGhostIfCorrect(typedKeys: Int, afterCommit: Bool) -> Bool {
            t.ghostChecks += 1
            guard let g = session.view.ghost else { t.ghostChecksWithoutGhost += 1; lastGhost = nil; return false }
            let isNew = g != lastGhost
            lastGhost = g
            let gr = Array(g.reading), gs = Array(g.text)
            let readingOK = readingStart + gr.count <= reading.count && reading[readingStart..<(readingStart + gr.count)].elementsEqual(gr)
            let surfaceOK = surfaceStart + gs.count <= surface.count && surface[surfaceStart..<(surfaceStart + gs.count)].elementsEqual(gs)
            let tabKey = 1
            func keysSavedByTab(acceptingReading accepted: String) -> Int { Romaji.keys(for: accepted).count - typedKeys - tabKey }
            let gain = keysSavedByTab(acceptingReading: g.reading)
            if isNew {
                t.shown += 1
                if afterCommit { t.idleShown += 1 }
                if !readingOK {
                    t.wrong += 1
                    var correctHeadLength = 0
                    while correctHeadLength < gr.count, readingStart + correctHeadLength < reading.count,
                          gr[correctHeadLength] == reading[readingStart + correctHeadLength] { correctHeadLength += 1 }
                    if keysSavedByTab(acceptingReading: String(gr[..<correctHeadLength])) >= minKeysSavedToAccept { t.wrongWithUsefulHead += 1 }
                } else if !surfaceOK { t.wrongSurface += 1 } else if gain < minKeysSavedToAccept { t.small += 1 }
                if verbose {
                    let mark = !readingOK ? "✗" : !surfaceOK ? "△" : gain < minKeysSavedToAccept ? "・" : "○"
                    print("    \(mark) \(String(surface[..<surfaceStart]).suffix(12))｜\(g.text)  (\(g.source), +\(gain))")
                }
            }
            guard readingOK, surfaceOK, gain >= minKeysSavedToAccept else { return false }
            press(.tab)
            t.accepted += 1
            if afterCommit { t.idleAccepted += 1 }
            t.acceptedKana += gr.count
            readingStart += gr.count
            surfaceStart += gs.count
            lastGhost = nil
            return true
        }

        while readingStart < reading.count {
            if acceptGhostIfCorrect(typedKeys: 0, afterCommit: true) { continue }
            guard let ci = rEnds.firstIndex(where: { $0 > readingStart }) else { break }
            let keys = Array(Romaji.keys(for: String(reading[readingStart..<rEnds[ci]])))
            var acceptedMidway = false
            for (i, k) in keys.enumerated() {
                press(.char(k))
                if i < keys.count - 1, acceptGhostIfCorrect(typedKeys: i + 1, afterCommit: false) {
                    acceptedMidway = true
                    break
                }
            }
            if acceptedMidway { continue }
            let before = committed.count
            press(.enter)
            let out = String(committed.dropFirst(before))
            let want = String(surface[surfaceStart..<sEnds[ci]])
            if out != want {
                t.misconverted += 1
                if verbose { print("    誤変換: \(out) ≠ \(want)") }
            }
            readingStart = rEnds[ci]
            surfaceStart = sEnds[ci]
            lastGhost = nil
        }
        return t
    }
}
