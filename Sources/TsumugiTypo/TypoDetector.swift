import CoreML
import Foundation
import TsumugiCore

// 外部: sbintuitions/ja-typo-detector-modernbert-ja-base-* (MIT) を Tools/convert_typo_detector.py で Core ML に変換したもの。トークンごとに誤りの種類を付ける
public final class TypoDetector {
    // 外部: 生の値はモデルの metadata の labels に合わせる
    public enum Label: String, CaseIterable {
        case ok = "OK"
        case missingCharacter = "deletion"
        case extraCharacter = "insertion_a"
        case repeatedSequence = "insertion_b"
        case sameReadingKanji = "kanji-conversion_a"
        case similarReadingKanji = "kanji-conversion_b"
        case substitutedCharacter = "substitution"
        case swappedNeighbors = "transposition"
        case others
    }

    public struct Finding: Equatable {
        public var characterRange: Range<Int>
        public var text: String
        public var label: Label
        public var probability: Float
        public var okProbability: Float
    }

    // 外部: モデルの入力長。先頭と末尾の特殊トークンを含む
    public static let length = 128

    private let model: MLModel
    private let tokenizer: UnigramTokenizer
    private let labels: [Label]
    private let ids: MLMultiArray
    private let mask: MLMultiArray
    private let lock = NSLock()

    public init?(directory: URL, computeUnits: MLComputeUnits = .all) {
        let compiled = directory.appendingPathComponent("TypoDetector.mlmodelc")
        let package = directory.appendingPathComponent("TypoDetector.mlpackage")
        let fm = FileManager.default
        do {
            if !fm.fileExists(atPath: compiled.path) {
                guard fm.fileExists(atPath: package.path) else { return nil }
                let tmp = try MLModel.compileModel(at: package)
                try? fm.removeItem(at: compiled)
                try fm.moveItem(at: tmp, to: compiled)
            }
            let config = MLModelConfiguration()
            config.computeUnits = computeUnits
            model = try MLModel(contentsOf: compiled, configuration: config)
            tokenizer = try UnigramTokenizer(url: directory.appendingPathComponent("tokenizer.json"))
            ids = try MLMultiArray(shape: [1, NSNumber(value: Self.length)], dataType: .int32)
            mask = try MLMultiArray(shape: [1, NSNumber(value: Self.length)], dataType: .int32)
        } catch {
            return nil
        }
        let names = (model.modelDescription.metadata[.creatorDefinedKey] as? [String: String])?["labels"]?.split(separator: ",").map(String.init)
        labels = (names ?? Label.allCases.map(\.rawValue)).map { Label(rawValue: $0) ?? .others }
    }

    public func detect(_ text: String) -> [Finding] {
        let all = tokenizer.encode(text)
        let tokens = Array(all.suffix(Self.length - 2))
        guard !tokens.isEmpty else { return [] }
        lock.lock()
        defer { lock.unlock() }
        let idp = ids.dataPointer.assumingMemoryBound(to: Int32.self)
        let mp = mask.dataPointer.assumingMemoryBound(to: Int32.self)
        for i in 0..<Self.length {
            idp[i] = Int32(tokenizer.padID)
            mp[i] = 0
        }
        idp[0] = Int32(tokenizer.bosID)
        for (i, t) in tokens.enumerated() { idp[i + 1] = Int32(t.id) }
        idp[tokens.count + 1] = Int32(tokenizer.eosID)
        for i in 0..<(tokens.count + 2) { mp[i] = 1 }
        guard let input = try? MLDictionaryFeatureProvider(dictionary: ["input_ids": ids, "attention_mask": mask]),
              let out = try? model.prediction(from: input),
              let probs = out.featureValue(for: "probs")?.multiArrayValue else { return [] }

        let k = labels.count
        // 外部: Core ML の出力は float16 で、行の端が詰められていないことがある。添字は 3 次元のまま渡す
        func p(_ pos: Int, _ label: Int) -> Float { probs[[0, NSNumber(value: pos), NSNumber(value: label)]].floatValue }
        return Self.findings(tokens, in: text) { i in
            var best = 0
            for l in 1..<k where p(i + 1, l) > p(i + 1, best) { best = l }
            return best == 0 ? nil : Judgement(label: labels[best], probability: p(i + 1, best), okProbability: p(i + 1, 0))
        }
    }

    struct Judgement {
        var label: Label
        var probability: Float
        var okProbability: Float
    }

    static func findings(_ tokens: [UnigramTokenizer.Token], in text: String, judge: (Int) -> Judgement?) -> [Finding] {
        var characterAt: [Int] = []
        for (c, ch) in text.enumerated() { for _ in ch.unicodeScalars { characterAt.append(c) } }
        characterAt.append(text.count)
        let chars = Array(text)
        var found: [Finding] = []
        for (i, t) in tokens.enumerated() {
            guard let j = judge(i) else { continue }
            let lower = characterAt[t.scalarRange.lowerBound]
            let range = lower..<max(lower + 1, characterAt[t.scalarRange.upperBound])
            if found.last?.characterRange == range { continue }
            found.append(Finding(characterRange: range, text: String(chars[range]), label: j.label,
                                 probability: j.probability, okProbability: j.okProbability))
        }
        return found
    }
}
