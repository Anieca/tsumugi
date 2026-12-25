import Foundation

public struct LearnedWord: Codable, Equatable {
    public var reading: String
    public var surface: String
    public var lid: UInt16
    public var rid: UInt16
    public var cost: Int32
    public var count: Double
    public var last: Double
}

public struct PhraseRecord: Codable, Equatable {
    public var reading: String
    public var surface: String
    public var count: Double
    public var last: Double
}

public final class UserModel {
    struct Snapshot: Codable {
        var version = 1
        var words: [String: [LearnedWord]] = [:]
        var phrases: [String: PhraseRecord] = [:]
        var nexts: [String: [String: PhraseRecord]] = [:]
        var readingStreams: [String]?

        enum CodingKeys: String, CodingKey {
            case version, words, phrases, nexts
            case readingStreams = "log"
        }
    }

    private let lock = NSLock()
    private var snap = Snapshot()
    private let fileURL: URL?
    private var saveScheduled = false
    private let saveQueue = DispatchQueue(label: "tsumugi.usermodel.save", qos: .utility)
    public var now: () -> Double = { Date().timeIntervalSince1970 }
    public var isPaused = false

    public static let maxHabitOrder = 8
    private static let minHabitOrder = 3
    private static let maxHabitKana = 30000
    private var habitChars: [Character] = []
    private var habitPositionsAfterTrigram: [String: [Int32]] = [:]
    private static let streamBreak: Character = "\n"

    public static let maxLearnedLength = 24

    public init(fileURL: URL?) {
        self.fileURL = fileURL
        if let fileURL, let data = try? Data(contentsOf: fileURL),
           let s = try? JSONDecoder().decode(Snapshot.self, from: data) {
            snap = s
        }
        rebuildHabit()
    }

    public static func defaultURL() -> URL {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Tsumugi", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("user_model.json")
    }

    private func recency(_ last: Double, _ t: Double) -> Double {
        max(0.2, pow(0.5, max(0, t - last) / (60 * 86400)))
    }

    public func learnChoice(reading: String, surface: String, lid: UInt16, rid: UInt16, cost: Int32, firstCandidateCost: Int32) {
        guard !isPaused, !reading.isEmpty, reading.count <= Self.maxLearnedLength else { return }
        lock.lock(); defer { lock.unlock() }
        let t = now()
        var list = snap.words[reading] ?? []
        if let i = list.firstIndex(where: { $0.surface == surface }) {
            list[i].count += 1
            list[i].last = t
            list[i].cost = min(list[i].cost, firstCandidateCost)
        } else {
            list.append(LearnedWord(reading: reading, surface: surface, lid: lid, rid: rid,
                                    cost: min(cost, firstCandidateCost), count: 1, last: t))
        }
        snap.words[reading] = list
        scheduleSave()
    }

    public func unlearnChoice(reading: String, surface: String) {
        lock.lock(); defer { lock.unlock() }
        guard var list = snap.words[reading], let i = list.firstIndex(where: { $0.surface == surface }) else { return }
        list[i].count -= 1
        if list[i].count <= 0 { list.remove(at: i) }
        snap.words[reading] = list.isEmpty ? nil : list
        scheduleSave()
    }

    public func learnedWords(reading: String) -> [(word: LearnedWord, effectiveCost: Int32)] {
        lock.lock(); defer { lock.unlock() }
        guard let list = snap.words[reading] else { return [] }
        let t = now()
        return list.map { w in
            let base = min(1500 + 1500 * log2(1 + w.count), 7000) * recency(w.last, t)
            let recentlyChosen = 800 * pow(0.5, max(0, t - w.last) / 86400)
            let shortReadingScale = min(1, Double(reading.count - 1) / 3)
            return (w, w.cost - Int32((base + recentlyChosen) * shortReadingScale) - 50)
        }
    }

    public var learnedSurfaces: Set<String> {
        lock.lock(); defer { lock.unlock() }
        return Set(snap.words.values.flatMap { $0.map(\.surface) }.filter { $0.count >= 2 })
    }

    public var hasLearnedWords: Bool {
        lock.lock(); defer { lock.unlock() }
        return !snap.words.isEmpty
    }

    public func recordReading(_ reading: String, continuesPreviousCommit: Bool) {
        guard !isPaused, !reading.isEmpty, !reading.contains(Self.streamBreak) else { return }
        lock.lock(); defer { lock.unlock() }
        var log = snap.readingStreams ?? []
        if continuesPreviousCommit, !log.isEmpty {
            log[log.count - 1] += reading
        } else {
            log.append(reading)
            appendHabit(Self.streamBreak)
        }
        snap.readingStreams = log
        reading.forEach(appendHabit)
        if habitChars.count > Self.maxHabitKana * 11 / 10 {
            var total = habitChars.count
            while total > Self.maxHabitKana, log.count > 1 { total -= log.removeFirst().count + 1 }
            snap.readingStreams = log
            rebuildHabit()
        }
        scheduleSave()
    }

    private func appendHabit(_ c: Character) {
        let i = habitChars.count
        habitChars.append(c)
        let n = Self.minHabitOrder
        guard c != Self.streamBreak, i >= n, !habitChars[(i - n)..<i].contains(Self.streamBreak) else { return }
        habitPositionsAfterTrigram[String(habitChars[(i - n)..<i]), default: []].append(Int32(i))
    }

    private func rebuildHabit() {
        habitChars = []
        habitPositionsAfterTrigram = [:]
        for stream in snap.readingStreams ?? [] {
            appendHabit(Self.streamBreak)
            stream.forEach(appendHabit)
        }
    }

    public func habit(after reading: String) -> Habit? {
        let ctx = Array(reading.suffix(Self.maxHabitOrder))
        let n = Self.minHabitOrder
        guard ctx.count >= n else { return nil }
        lock.lock(); defer { lock.unlock() }
        guard let positions = habitPositionsAfterTrigram[String(ctx.suffix(n))] else { return nil }
        var found: [(length: Int, next: Character)] = []
        for p in positions {
            let pos = Int(p)
            var len = n
            while len < ctx.count, pos - 1 - len >= 0, habitChars[pos - 1 - len] == ctx[ctx.count - 1 - len] { len += 1 }
            found.append((len, habitChars[pos]))
        }
        for length in stride(from: ctx.count, through: n, by: -1) {
            let hits = found.filter { $0.length >= length }
            guard hits.count >= Self.occurrencesNeeded(matchLength: length) else { continue }
            var next: [Character: Float] = [:]
            for h in hits { next[h.next, default: 0] += 1 / Float(hits.count) }
            // 根拠: 重みをこれより強くすると、癖のない文章で外れた先読みが増えた (Tools/eval)
            let evidence = Float(hits.count) / Float(hits.count + 2)
            let reach: Float = length >= 5 ? 1 : (length == 4 ? 0.7 : 0.5)
            return Habit(nextKanaShares: next, weightAgainstLLM: min(0.85, evidence * reach))
        }
        return nil
    }

    static func occurrencesNeeded(matchLength: Int) -> Int { matchLength >= 6 ? 1 : 2 }

    public struct Stats { public let words: Int; public let phrases: Int }

    public var stats: Stats {
        lock.lock(); defer { lock.unlock() }
        return Stats(words: snap.words.values.reduce(0) { $0 + $1.count }, phrases: snap.phrases.count)
    }

    public func forgetAll() {
        lock.lock()
        snap = Snapshot()
        rebuildHabit()
        lock.unlock()
        saveNow()
    }

    private func scheduleSave() {
        guard fileURL != nil, !saveScheduled else { return }
        saveScheduled = true
        saveQueue.asyncAfter(deadline: .now() + 2) { [weak self] in self?.saveNow() }
    }

    public func saveNow() {
        guard let fileURL else { return }
        lock.lock()
        saveScheduled = false
        let data = try? JSONEncoder().encode(snap)
        lock.unlock()
        guard let data else { return }
        try? data.write(to: fileURL, options: .atomic)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: fileURL.path)
    }
}
