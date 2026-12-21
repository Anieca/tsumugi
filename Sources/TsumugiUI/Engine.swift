import AppKit
import Carbon.HIToolbox
import Foundation
import TsumugiCore
import TsumugiLLM

public final class Engine {
    public static let shared = Engine()

    public let userModel: UserModel
    public let converter: Converter?
    public let latinLexicon: LatinLexicon
    private var segmenter: MixedSegmenter?
    private let neural = NeuralProxy()
    private let defaults = UserDefaults.standard
    private let storage: StorageOverride

    private init() {
        let env = ProcessInfo.processInfo.environment
        storage = StorageOverride(env["TSUMUGI_USER_MODEL"])
        userModel = UserModel(fileURL: storage.userModelURL)
        latinLexicon = LatinLexicon(fileURL: storage.usesStandardFiles ? LatinLexicon.defaultURL() : nil)
        let dictURL = Self.locate(resource: "system", ext: "dict", env: env["TSUMUGI_DICT"], dev: "build/system.dict")
        if let dictURL, let dict = try? SystemDictionary(url: dictURL) {
            converter = Converter(dictionary: dict, userModel: userModel)
        } else {
            converter = nil
            NSLog("Tsumugi: 辞書が見つかりません")
        }
        segmenter = converter.map { MixedSegmenter(converter: $0, lexicon: latinLexicon) }
        userModel.isPaused = defaults.bool(forKey: "learningPaused")
        if let modelURL = Self.locate(resource: "zenz", ext: "gguf", env: env["TSUMUGI_MODEL"], dev: "vendor/models/zenz-v3.2-small-Q5_K_M.gguf") {
            DispatchQueue.global(qos: .userInitiated).async { [neural] in
                neural.model = ZenzModel(path: modelURL.path)
                if neural.model == nil { NSLog("Tsumugi: LLM を読み込めませんでした") }
            }
        }
    }

    private static func locate(resource: String, ext: String, env: String?, dev: String) -> URL? {
        if let url = Bundle.main.url(forResource: resource, withExtension: ext) { return url }
        let candidates = [env, FileManager.default.currentDirectoryPath + "/" + dev].compactMap { $0 }
        return candidates.map(URL.init(fileURLWithPath:)).first { FileManager.default.fileExists(atPath: $0.path) }
    }

    public func makeSession() -> Session? {
        guard let converter else { return nil }
        let s = Session(converter: converter, userModel: userModel, neural: neural)
        s.predictionEnabled = predictionEnabled
        s.mixed = mixedInputEnabled ? segmenter : nil
        s.autoSpacing = autoSpacingEnabled
        return s
    }

    public var isNeuralReady: Bool { neural.model != nil }

    public private(set) lazy var proofreader: Proofreader? = converter.map { Proofreader(converter: $0, scorer: neural) }
    public private(set) lazy var grammarChecker = GrammarChecker(scorer: neural)

    public var learningPaused: Bool {
        get { userModel.isPaused }
        set {
            userModel.isPaused = newValue
            defaults.set(newValue, forKey: "learningPaused")
        }
    }

    public var predictionEnabled: Bool {
        get { defaults.object(forKey: "predictionEnabled") as? Bool ?? true }
        set { defaults.set(newValue, forKey: "predictionEnabled") }
    }

    public var proofreadEnabled: Bool {
        get { defaults.object(forKey: "proofreadEnabled") as? Bool ?? true }
        set { defaults.set(newValue, forKey: "proofreadEnabled") }
    }

    public var autoSpacingEnabled: Bool {
        get { defaults.object(forKey: "autoSpacingEnabled") as? Bool ?? true }
        set { defaults.set(newValue, forKey: "autoSpacingEnabled") }
    }

    public private(set) lazy var writingLog: WritingLog = {
        let extra = defaults.stringArray(forKey: "writingLogExcludedApps") ?? []
        return WritingLog(directory: storage.usesStandardFiles ? WritingLog.defaultDirectory() : nil,
                          isEnabled: defaults.bool(forKey: "writingLogEnabled"),
                          excludedApps: WritingLog.defaultExcludedApps.union(extra))
    }()

    public var writingLogEnabled: Bool {
        get { writingLog.isEnabled }
        set {
            writingLog.isEnabled = newValue
            defaults.set(newValue, forKey: "writingLogEnabled")
        }
    }

    public var mixedInputEnabled: Bool {
        get { defaults.object(forKey: "mixedInputEnabled") as? Bool ?? true }
        set { defaults.set(newValue, forKey: "mixedInputEnabled") }
    }

    public var mixedSegmenter: MixedSegmenter? { mixedInputEnabled ? segmenter : nil }

    private lazy var declined = DeclinedCorrections(keys: defaults.stringArray(forKey: "ignoredCorrections") ?? [])

    public var ignoredCorrections: Set<String> { declined.keys }

    public func noteShown(_ correction: Correction) {
        let before = declined.keys
        declined.noteShown(correction)
        guard declined.keys != before else { return }
        defaults.set(Array(declined.keys), forKey: "ignoredCorrections")
    }
}

private enum StorageOverride: Equatable {
    case standard
    case inMemoryForVerification
    case userModelFile(URL)

    init(_ value: String?) {
        switch value {
        case nil: self = .standard
        case "none"?: self = .inMemoryForVerification
        case let path?: self = .userModelFile(URL(fileURLWithPath: path))
        }
    }

    var userModelURL: URL? {
        switch self {
        case .standard: return UserModel.defaultURL()
        case .inMemoryForVerification: return nil
        case .userModelFile(let url): return url
        }
    }

    var usesStandardFiles: Bool { self == .standard }
}

final class NeuralProxy: NeuralAssist {
    private let lock = NSLock()
    private var stored: ZenzModel?

    var model: ZenzModel? {
        get { lock.lock(); defer { lock.unlock() }; return stored }
        set { lock.lock(); stored = newValue; lock.unlock() }
    }

    func convert(reading: String, leftContext: String, isCancelled: () -> Bool) -> String? {
        model?.convert(reading: reading, leftContext: leftContext, isCancelled: isCancelled)
    }

    func predict(readingPrefix: String, leftContext: String, habit: HabitHint?, isCancelled: () -> Bool) -> NeuralPrediction? {
        model?.predict(readingPrefix: readingPrefix, leftContext: leftContext, habit: habit, isCancelled: isCancelled)
    }
}

extension NeuralProxy: ProofreadScorer {
    func reconvert(reading: String, leftContext: String, isCancelled: () -> Bool) -> String? {
        model?.reconvert(reading: reading, leftContext: leftContext, isCancelled: isCancelled)
    }

    func logProbability(surface: String, reading: String, leftContext: String) -> Float? {
        model?.logProbability(surface: surface, reading: reading, leftContext: leftContext)
    }

    func logProbability(text: String, leftContext: String) -> Float? {
        model?.logProbability(text: text, leftContext: leftContext)
    }
}

extension NeuralProxy: TextScorer {
    func tokens(text: String, leftContext: String, alternatives: Int) -> [ScoredToken] {
        model?.tokens(text: text, leftContext: leftContext, alternatives: alternatives) ?? []
    }
}

public enum KeyMapping {
    public static func key(for e: NSEvent) -> Key? {
        let mods = e.modifierFlags.intersection([.command, .control, .option, .shift])
        if mods.contains(.command) || mods.contains(.option) { return nil }
        let shift = mods.contains(.shift)
        if mods.contains(.control) {
            switch e.charactersIgnoringModifiers?.lowercased() {
            case "j": return .hiragana
            case "k": return .katakana
            case "l", ";": return .latin
            case "h": return .backspace
            case "m": return .enter
            case "n": return .down
            case "p": return .up
            case "g": return .escape
            default: return nil
            }
        }
        switch Int(e.keyCode) {
        case kVK_Return, kVK_ANSI_KeypadEnter: return .enter
        case kVK_Tab: return .tab
        case kVK_Space: return shift ? .shiftSpace : .space
        case kVK_Delete: return .backspace
        case kVK_Escape: return .escape
        case kVK_LeftArrow: return shift ? .shiftLeft : .left
        case kVK_RightArrow: return shift ? .shiftRight : .right
        case kVK_DownArrow: return .down
        case kVK_UpArrow: return .up
        case kVK_F6: return .hiragana
        case kVK_F7: return .katakana
        case kVK_F10: return .latin
        default: break
        }
        if let s = e.characters, s.count == 1, let c = s.first, let a = c.asciiValue, (0x21...0x7E).contains(a) {
            return .char(c)
        }
        return nil
    }
}
