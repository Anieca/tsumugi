import Foundation
import TsumugiCore

enum Insights {
    struct Finding {
        var category: String
        var reading: String
        var chosen: String
        var top: String
        var count: Double
    }

    static let categories: [String: String] = [
        "katakana": "選び直した語がカタカナ (辞書の 1 番目は別の表記)",
        "unknown-word": "選び直した語が辞書の候補にない",
        "homophone": "選び直した語は候補にあるが 1 番目ではない (同音の取り違え)",
        "width": "全角と半角・記号の形を選び直した (変換の誤りではない)",
        "short-reading": "一字の読みで選び直した (文節を伸び縮みさせた名残り。変換の誤りとは限らない)",
        "spelling-preference": "ひらがなと漢字の書き分けを選び直した (好みの表記)",
        "latin-false-positive": "英字にされた語を、かなに直した",
        "retype-after-commit": "確定した直後に消して打ち直した",
    ]

    static func run(dataDirectory: URL, outDirectory: URL, converter: Converter) throws {
        var findings: [Finding] = []
        let model = dataDirectory.appendingPathComponent("user_model.json")
        if let data = try? Data(contentsOf: model),
           let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
           let words = json["words"] as? [String: [[String: Any]]] {
            for (reading, list) in words {
                guard let best = list.max(by: { ($0["count"] as? Double ?? 0) < ($1["count"] as? Double ?? 0) }),
                      let surface = best["surface"] as? String else { continue }
                let candidates = converter.segmentCandidates(reading, limit: 60).map(\.surface)
                let top = candidates.first ?? ""
                guard top != surface else { continue }
                let category = CorrectionKind.classify(reading: reading, chosen: surface, top: top, candidates: candidates).rawValue
                findings.append(Finding(category: category, reading: reading, chosen: surface, top: top, count: best["count"] as? Double ?? 1))
            }
        }
        let latin = dataDirectory.appendingPathComponent("latin_words.json")
        if let data = try? Data(contentsOf: latin),
           let json = try JSONSerialization.jsonObject(with: data) as? [String: [String: Any]] {
            for (lower, entry) in json {
                let rejected = entry["rejected"] as? Int ?? 0
                guard rejected > 0 else { continue }
                findings.append(Finding(category: "latin-false-positive", reading: lower, chosen: "(かな)", top: lower, count: Double(rejected)))
            }
        }
        var rates = [String: [String: Int]]()
        findings += commitsErasedWithinSecondsAndRetyped(in: dataDirectory.appendingPathComponent("writing"), rates: &rates)

        try FileManager.default.createDirectory(at: outDirectory, withIntermediateDirectories: true)
        let day = ISO8601DateFormatter.string(from: Date(), timeZone: .current, formatOptions: [.withFullDate])
        var summary: [[String: Any]] = []
        var local = "# 入力ログの分析 \(day) (この Mac の中だけ。公開しない)\n"
        for (key, title) in categories.sorted(by: { $0.key < $1.key }) {
            let items = findings.filter { $0.category == key }.sorted { $0.count > $1.count }
            let miss = CorrectionKind(rawValue: key)?.isConversionMiss ?? ["latin-false-positive", "retype-after-commit"].contains(key)
            summary.append(["category": key, "title": title, "count": items.count, "weight": items.reduce(0) { $0 + $1.count }, "miss": miss])
            local += "\n## \(key): \(title) — \(items.count) 件\n"
            for f in items.prefix(30) { local += "- \(f.reading) → \(f.chosen) (1 番目: \(f.top)、\(Int(f.count)) 回)\n" }
        }
        let summaryData = try JSONSerialization.data(withJSONObject: ["date": day, "categories": summary, "retyping": rates], options: [.prettyPrinted, .sortedKeys])
        try summaryData.write(to: outDirectory.appendingPathComponent("summary.json"))
        try local.write(to: outDirectory.appendingPathComponent("\(day).md"), atomically: true, encoding: .utf8)
        print(String(data: summaryData, encoding: .utf8)!)
    }

    static func commitsErasedWithinSecondsAndRetyped(in directory: URL, rates: inout [String: [String: Int]]) -> [Finding] {
        guard let files = try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil) else { return [] }
        var out: [Finding] = []
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        for file in files where file.pathExtension == "jsonl" {
            guard let text = try? String(contentsOf: file, encoding: .utf8) else { continue }
            var last: (kind: String, t: Double, s: String)?
            var deleted = 0
            var previousApp = "", previousVersion = ""
            for line in text.split(separator: "\n") {
                guard let data = line.data(using: .utf8),
                      let e = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                      let kind = e["k"] as? String, let stamp = e["t"] as? String,
                      let t = iso.date(from: stamp)?.timeIntervalSince1970 else { last = nil; continue }
                let app = e["app"] as? String ?? "?"
                let version = e["version"] as? String ?? ""
                if app != previousApp || version != previousVersion || app == "?" { last = nil }
                previousApp = app
                previousVersion = version
                if kind == "commit", !version.isEmpty, app != "?" {
                    rates[version, default: [:]]["commits", default: 0] += 1
                }
                let s = e["s"] as? String ?? ""
                if kind == "delete", let l = last, l.kind == "commit", t >= l.t, t - l.t < 10 {
                    deleted = e["n"] as? Int ?? 1
                    last = (kind, t, l.s)
                    continue
                }
                if kind == "commit", let l = last, l.kind == "delete", deleted > 0, t >= l.t, t - l.t < 20 {
                    if !version.isEmpty { rates[version, default: [:]]["retyped", default: 0] += 1 }
                    out.append(Finding(category: "retype-after-commit", reading: "", chosen: s, top: l.s, count: 1))
                }
                deleted = 0
                last = (kind, t, s)
            }
        }
        return out
    }
}

