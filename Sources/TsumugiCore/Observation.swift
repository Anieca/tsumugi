import Foundation

typealias Counts = [String: Int]

final class ObservationStore {
    private let queue = DispatchQueue(label: "tsumugi.observation", qos: .utility)
    private var url: URL?
    private var rows = [String: [String: Counts]]()
    private var dirty = false
    private let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev"

    func add(_ counts: Counts, app: String, group: String, at: Date, directory: URL) {
        queue.async { [self] in
            let date = Calendar(identifier: .gregorian).dateComponents([.year, .month, .day], from: at)
            let day = String(format: "%04d-%02d-%02d", date.year!, date.month!, date.day!)
            let file = directory.appendingPathComponent("metrics-\(day)-\(version).json")
            if file != url {
                save()
                if dirty { return }
                if FileManager.default.fileExists(atPath: file.path) {
                    guard let data = try? Data(contentsOf: file),
                          let old = try? JSONDecoder().decode([String: [String: Counts]].self, from: data) else { return }
                    rows = old
                } else { rows = [:] }
                url = file
            }
            rows[app, default: [:]][group, default: [:]].merge(counts, uniquingKeysWith: +)
            if !dirty {
                dirty = true
                queue.asyncAfter(deadline: .now() + 2) { self.save() }
            }
        }
    }

    private func save() {
        guard dirty, let url else { return }
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true,
                                                    attributes: [.posixPermissions: 0o700])
            try JSONEncoder().encode(rows).write(to: url, options: .atomic)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
            dirty = false
        } catch { NSLog("Tsumugi: 操作集計を保存できませんでした") }
    }

    func flush() { queue.sync { save() } }
    func clear() { queue.sync { dirty = false; rows = [:]; url = nil } }
}

public final class InputObservation {
    public enum End: String { case tab, typed, different, escape, continued, replaced, left, expired }
    public enum Application: String { case success, failure, unknown }
    private let write: (String, Counts) -> Void
    let valid: () -> Bool
    public let app: String
    private var group = "0.single.start"
    private var previous: TimeInterval?
    private var committed: (TimeInterval, String)?
    private var actions = Counts()
    private var original: String?
    private var accepted = false
    private var hiddenAt: TimeInterval?
    private var proposal: (ghost: Ghost?, start: TimeInterval, group: String, length: Int)?
    static var now: TimeInterval { ProcessInfo.processInfo.systemUptime }

    init(app: String, valid: @escaping () -> Bool, write: @escaping (String, Counts) -> Void) {
        self.app = app
        self.valid = valid
        self.write = write
    }

    public var isValid: Bool { valid() }

    static func bin(_ value: Int, _ limits: [Int]) -> String {
        limits.first(where: { value <= $0 }).map(String.init) ?? "more"
    }

    func context(_ text: String, length: Int) {
        let mixed = text.contains { $0.isASCII && $0.isLetter } && text.contains { !$0.isASCII }
        let interval = previous.map { Self.bin(Int((Self.now - $0) * 1000), [100, 300]) } ?? "start"
        group = Self.bin(length, [0, 4, 12]) + (mixed ? ".mixed." : ".single.") + interval
    }

    public func shortcut(undo: Bool) {
        if undo, let (at, bucket) = committed, Self.now - at < 10 { write(bucket, ["undoAfter": 1]) }
        committed = nil
    }

    func begin(_ key: Key) {
        if key == .backspace, let (at, bucket) = committed, Self.now - at < 10 { write(bucket, ["deleteAfter": 1]) }
        committed = nil
        if key == .escape { end(.escape) }
        if key == .latin { action("latin") }
    }

    func finishKey(cancelled: Bool) {
        previous = Self.now
        if cancelled {
            write(group, ["cancel": 1])
            reset()
        }
    }

    public func latency(since start: TimeInterval) {
        write(group, ["key." + Self.ms(Self.now - start): 1])
    }

    static func ms(_ time: TimeInterval) -> String {
        bin(Int(ceil(time * 1000)), [1, 2, 4, 8, 12, 16, 24, 32, 50, 100, 200, 500, 1000, 3000])
    }

    func action(_ name: String) { actions[name, default: 0] += 1 }
    func selecting(_ text: String) { original = text; action("open") }
    func held(_ text: String) {
        if let original, original != text { actions["changed"] = 1 }
        original = nil
    }
    func back() { original = nil; action("back") }

    func commit(_ text: String, length: Int) {
        context(text, length: length)
        held(text)
        actions["commit"] = 1
        actions[accepted ? "completion" : actions["changed"] == 1 ? "other" : "first"] = 1
        if !accepted && actions["open"] != nil && actions["changed"] == nil { actions["returned"] = 1 }
        for key in ["resize", "latin", "choice"] where actions[key] != nil { actions[key + "Commits"] = 1 }
        actions["steps." + Self.bin((actions["open"] ?? 0) + (actions["choice"] ?? 0), [0, 1, 2, 4, 8])] = 1
        write(group, actions)
        committed = (Self.now, group)
        reset()
    }

    private func reset() { actions = [:]; original = nil; accepted = false }

    func show(_ ghost: Ghost?, prefix: Int = 0) {
        if let proposal, proposal.ghost == ghost { return }
        end(.replaced)
        hiddenAt = nil
        proposal = (ghost, Self.now, group, max(0, (ghost?.reading.count ?? 0) - prefix))
    }

    func progress(_ kana: String, pending: String, visible: Ghost?) {
        guard let g = proposal?.ghost else { return }
        if kana == g.reading && pending.isEmpty { end(.typed) }
        else if !g.reading.hasPrefix(kana) || (!pending.isEmpty && !Romaji.isTyping(pending, toward: String(g.reading.dropFirst(kana.count)))) {
            end(.different)
        } else if visible == nil && hiddenAt == nil { hiddenAt = Self.now }
    }

    func accept(prefix: Int) {
        accepted = true
        if let ghost = proposal?.ghost { proposal?.length = max(0, ghost.reading.count - prefix) }
        end(.tab)
    }

    public func end(_ reason: End) {
        guard let p = proposal else { return }
        proposal = nil
        let name = p.ghost == nil ? "fix." : "ghost."
        var counts = [name + "shown": 1, name + reason.rawValue: 1,
                      name + "ms." + Self.ms((hiddenAt ?? Self.now) - p.start): 1]
        if p.ghost != nil && reason == .tab { counts["saved." + Self.bin(p.length, [0, 2, 4, 8, 16])] = 1 }
        write(p.group, counts)
    }

    public func correction() { show(nil) }

    public func application() -> (Application) -> Void {
        guard let proposal, proposal.ghost == nil else { return { _ in } }
        let group = proposal.group
        end(.tab)
        var pending = true
        return { [write, group] result in
            guard pending else { return }
            pending = false
            write(group, ["apply." + result.rawValue: 1])
        }
    }

    func neural() -> (String, TimeInterval, TimeInterval, Bool) -> Void {
        { [write, group] outcome, wait, run, late in
            write(group, ["zenz.requests": 1, "zenz." + outcome: 1, "zenz.timeout": late ? 1 : 0,
                          "wait." + Self.ms(wait): 1, "run." + Self.ms(run): 1])
        }
    }
}
