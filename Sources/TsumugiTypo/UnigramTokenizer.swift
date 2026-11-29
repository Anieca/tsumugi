import Foundation

/// SentencePiece の Unigram 方式のトークナイザ (Hugging Face の tokenizer.json を読む)。
///
/// 誤字検出モデル (ModernBERT-Ja) の形式に合わせている: 正規化なし、空白は「▁」に置き換え、先頭に「▁」を足さない、
/// 文全体を 1 つとして分割する。語彙にない文字は UTF-8 のバイト列 (<0xXX>) に分ける。
public final class UnigramTokenizer {
    public struct Token: Equatable {
        public var id: Int
        /// 元の文章での位置 (Unicode のスカラー値で数える)。バイト列に分けた文字は、同じ範囲を持つトークンが複数になる。
        public var range: Range<Int>
    }

    private var ids: [String: Int] = [:]
    private var scores: [Float] = []
    private var byteIDs: [Int] = Array(repeating: -1, count: 256)
    private var maxPieceLength = 1
    public let unknownID: Int
    public let bosID: Int
    public let eosID: Int
    public let padID: Int
    private let unknownScore: Float

    public init(url: URL) throws {
        let data = try Data(contentsOf: url)
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let model = json["model"] as? [String: Any], model["type"] as? String == "Unigram",
              let vocab = model["vocab"] as? [[Any]] else {
            throw CocoaError(.fileReadCorruptFile)
        }
        scores.reserveCapacity(vocab.count)
        var minScore = Float.greatestFiniteMagnitude
        for (i, entry) in vocab.enumerated() {
            guard let piece = entry.first as? String, let score = (entry.last as? NSNumber)?.floatValue else { continue }
            if ids[piece] == nil { ids[piece] = i }
            scores.append(score)
            minScore = min(minScore, score)
            if piece.count == 6, piece.hasPrefix("<0x"), piece.hasSuffix(">"), let b = UInt8(piece.dropFirst(3).dropLast(), radix: 16) {
                byteIDs[Int(b)] = i
            }
            maxPieceLength = max(maxPieceLength, piece.unicodeScalars.count)
        }
        unknownID = model["unk_id"] as? Int ?? 0
        unknownScore = minScore - 10
        bosID = ids["<s>"] ?? 1
        eosID = ids["</s>"] ?? 2
        padID = ids["<pad>"] ?? 3
    }

    /// 文章をトークンに分ける (先頭と末尾の特殊トークンは含めない)。
    public func encode(_ text: String) -> [Token] {
        let scalars = Array(text.unicodeScalars.map { $0 == " " ? "\u{2581}" : $0 })
        let n = scalars.count
        guard n > 0 else { return [] }
        // best[i]: 先頭から i 文字までの最良の分け方の点数。from[i]: その最後のトークン (始まりと ID、語彙になければ -1)
        var best = [Float](repeating: -.greatestFiniteMagnitude, count: n + 1)
        var from = [(start: Int, id: Int)](repeating: (0, -1), count: n + 1)
        best[0] = 0
        var piece = String.UnicodeScalarView()
        for i in 0..<n where best[i] > -.greatestFiniteMagnitude {
            piece.removeAll(keepingCapacity: true)
            var matched = false
            for j in i..<min(n, i + maxPieceLength) {
                piece.append(scalars[j])
                guard let id = ids[String(piece)] else { continue }
                if j == i { matched = true }
                let s = best[i] + scores[id]
                if s > best[j + 1] { best[j + 1] = s; from[j + 1] = (i, id) }
            }
            if !matched, best[i] + unknownScore > best[i + 1] {
                best[i + 1] = best[i] + unknownScore
                from[i + 1] = (i, -1)
            }
        }
        var out: [Token] = []
        var end = n
        while end > 0 {
            let (start, id) = from[end]
            if id >= 0 {
                out.append(Token(id: id, range: start..<end))
            } else {
                // 語彙にない文字: UTF-8 のバイトごとに (後ろから積むので逆順に)
                for b in String(scalars[start]).utf8.reversed() {
                    out.append(Token(id: byteIDs[Int(b)] >= 0 ? byteIDs[Int(b)] : unknownID, range: start..<end))
                }
            }
            end = start
        }
        return out.reversed()
    }
}
