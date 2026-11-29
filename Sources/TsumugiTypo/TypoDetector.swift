import CoreML
import Foundation
import TsumugiCore

/// 誤字脱字を見つけるモデル (sbintuitions/ja-typo-detector-modernbert-ja-base-*、MIT) を Core ML で動かす。
///
/// 文の各トークンに「誤りなし / 脱字 / 衍字 / 誤変換 / 誤字 / 転字 …」のどれかを付ける。直した文は出さない。
/// 直しの案は zenz とラティスで作る前提で、ここは「どこが、どんな種類の誤りらしいか」だけを返す。
/// モデルは `Tools/convert_typo_detector.py` で変換する (入力は長さ 128 に詰めたトークン列)。
public final class TypoDetector {
    public enum Label: String, CaseIterable {
        case ok = "OK"
        case deletion                              // 脱字 (1 文字の抜け)
        case insertionA = "insertion_a"            // 余分な 1 文字
        case insertionB = "insertion_b"            // 直前と同じ並びの繰り返し
        case kanjiConversionA = "kanji-conversion_a" // 同じ読みの漢字の取り違え
        case kanjiConversionB = "kanji-conversion_b" // 近い読みの漢字の取り違え
        case substitution                          // 1 文字の入れ替え
        case transposition                         // 隣どうしの入れ替え
        case others
    }

    /// 誤りらしいトークン 1 つ。
    public struct Finding: Equatable {
        /// 文章での位置 (Character で数える)。
        public var range: Range<Int>
        public var text: String
        public var label: Label
        /// そのラベルの確率。
        public var probability: Float
        /// 「誤りなし」の確率。
        public var okProbability: Float
    }

    public static let length = 128

    private let model: MLModel
    private let tokenizer: UnigramTokenizer
    private let labels: [Label]
    private let ids: MLMultiArray
    private let mask: MLMultiArray
    private let lock = NSLock()

    /// - Parameter directory: `TypoDetector.mlpackage` (または変換済みの `.mlmodelc`) と `tokenizer.json` のあるフォルダ。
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

    /// 文の各トークンを判定し、「誤りなし」以外になったものを返す。
    /// 長すぎる文 (126 トークン超) は末尾の 126 トークンだけを見る。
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

        // スカラー値の位置 → Character の位置
        var charIndex: [Int] = []
        for (c, ch) in text.enumerated() { for _ in ch.unicodeScalars { charIndex.append(c) } }
        charIndex.append(text.count)
        let chars = Array(text)
        let k = labels.count
        // 出力は float16 で、行の端が詰められていないことがある。添字は 3 次元のまま渡す
        func p(_ pos: Int, _ label: Int) -> Float { probs[[0, NSNumber(value: pos), NSNumber(value: label)]].floatValue }

        var found: [Finding] = []
        for (i, t) in tokens.enumerated() {
            var bestLabel = 0
            for l in 1..<k where p(i + 1, l) > p(i + 1, bestLabel) { bestLabel = l }
            guard bestLabel != 0 else { continue }
            let range = charIndex[t.range.lowerBound]..<max(charIndex[t.range.lowerBound] + 1, charIndex[t.range.upperBound])
            if let last = found.last, last.range == range { continue }   // バイト列に分けた同じ文字
            found.append(Finding(range: range, text: String(chars[range]), label: labels[bestLabel],
                                 probability: p(i + 1, bestLabel), okProbability: p(i + 1, 0)))
        }
        return found
    }
}
