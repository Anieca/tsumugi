import Foundation

public final class WritingLog {
    public enum Kind: String { case commit, direct, delete, fix, snapshot }

    /// 記録しないアプリ (パスワードを扱うもの)。パスワード欄ではそもそも入力メソッドが呼ばれないが、
    /// 検索欄などに打った内容も残さない。
    public static let defaultExcludedApps: Set<String> = [
        "com.apple.keychainaccess", "com.apple.Passwords",
        "com.1password.1password", "com.agilebits.onepassword7", "com.bitwarden.desktop",
        "com.lastpass.LastPass", "com.dashlane.dashlanephonefinal", "org.keepassxc.keepassxc",
    ]

    public var isEnabled: Bool {
        didSet { if !isEnabled { epoch += 1; flush() } }
    }
    public var excludedApps: Set<String> { didSet { epoch += 1 } }
    private var epoch = 0
    private let metrics = ObservationStore()

    public func observation(app: String?) -> InputObservation? {
        guard let directory, let app, !app.isEmpty, isEnabled, !excludedApps.contains(app) else { return nil }
        let valid = { [weak self, epoch] in self?.epoch == epoch }
        return InputObservation(app: app, valid: valid) { [weak self] group, counts in
            guard let self, valid() else { return }
            self.metrics.add(counts, app: app, group: group, at: self.now(), directory: directory)
        }
    }

    private let directory: URL?
    private let now: () -> Date
    private let lock = NSLock()
    private var pending: (kind: Kind, app: String, text: String, count: Int, at: Date)?
    private var dirty: Set<String> = []
    private var lastSnapshot: [String: String] = [:]

    /// - Parameter directory: 記録を置く場所。nil なら何も書かない (検証用)。
    public init(directory: URL?, isEnabled: Bool = false, excludedApps: Set<String> = WritingLog.defaultExcludedApps,
                now: @escaping () -> Date = Date.init) {
        self.directory = directory
        self.isEnabled = isEnabled
        self.excludedApps = excludedApps
        self.now = now
    }

    public static func defaultDirectory() -> URL {
        UserModel.defaultURL().deletingLastPathComponent().appendingPathComponent("writing", isDirectory: true)
    }

    public func commit(_ text: String, app: String?) { record(.commit, app: app, text: text) }

    public func direct(_ text: String, app: String?) { record(.direct, app: app, text: text) }

    public func delete(app: String?) { record(.delete, app: app, count: 1) }

    public func fix(from: String, to: String, app: String?) { record(.fix, app: app, text: from, to: to) }

    public func snapshot(_ text: String, app: String?) { record(.snapshot, app: app, text: text) }

    public func flush() {
        metrics.flush()
        lock.lock(); defer { lock.unlock() }
        flushPending()
    }

    public func eraseAll() {
        epoch += 1
        metrics.clear()
        lock.lock(); defer { lock.unlock() }
        pending = nil
        dirty = []
        lastSnapshot = [:]
        if let directory { try? FileManager.default.removeItem(at: directory) }
    }

    public var size: Int {
        guard let directory, let files = try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.fileSizeKey]) else { return 0 }
        return files.reduce(0) { $0 + ((try? $1.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0) }
    }

    private func record(_ kind: Kind, app: String?, text: String = "", count: Int = 0, to: String? = nil) {
        guard isEnabled else { return }
        let app = app ?? "?"
        guard !excludedApps.contains(app) else { return }
        lock.lock(); defer { lock.unlock() }
        switch kind {
        case .direct, .delete:
            if let p = pending, p.kind == kind, p.app == app {
                pending = (kind, app, p.text + text, p.count + count, p.at)
            } else {
                flushPending()
                pending = (kind, app, text, count, now())
            }
            dirty.insert(app)
        case .commit, .fix:
            guard !text.isEmpty else { return }
            flushPending()
            var event: [String: Any] = ["s": text]
            if let to { event["to"] = to }
            write(kind, app: app, at: now(), event)
            dirty.insert(app)
        case .snapshot:
            flushPending()
            guard dirty.contains(app), !text.isEmpty, lastSnapshot[app] != text else { return }
            dirty.remove(app)
            lastSnapshot[app] = text
            write(kind, app: app, at: now(), ["s": text])
        }
    }

    private func flushPending() {
        guard let p = pending else { return }
        pending = nil
        write(p.kind, app: p.app, at: p.at, p.kind == .delete ? ["n": p.count] : ["s": p.text])
    }

    private static let stamp: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f
    }()

    private func write(_ kind: Kind, app: String, at: Date, _ fields: [String: Any]) {
        guard let directory else { return }
        var event = fields
        event["t"] = Self.stamp.string(from: at)
        event["app"] = app
        event["k"] = kind.rawValue
        event["version"] = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
        guard var data = try? JSONSerialization.data(withJSONObject: event, options: [.sortedKeys, .withoutEscapingSlashes]) else { return }
        data.append(0x0A)
        let fm = FileManager.default
        if !fm.fileExists(atPath: directory.path) {
            try? fm.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        }
        let month = Calendar(identifier: .gregorian).dateComponents([.year, .month], from: at)
        let url = directory.appendingPathComponent(String(format: "%04d-%02d.jsonl", month.year ?? 0, month.month ?? 0))
        if let h = try? FileHandle(forWritingTo: url) {
            h.seekToEndOfFile(); h.write(data); try? h.close()
        } else {
            fm.createFile(atPath: url.path, contents: data, attributes: [.posixPermissions: 0o600])
        }
    }
}
