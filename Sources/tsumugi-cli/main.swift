import Foundation
import TsumugiCore
import TsumugiLLM
import TsumugiTypo

let usage = """
    開発用 CLI。変換エンジンと LLM を端末から試す。
      tsumugi-cli convert <読み>...                 辞書だけで変換 (上位 5 件)
      tsumugi-cli llm <読み> [左文脈]               LLM で変換し、ラティスで検証
      tsumugi-cli predict <読みの頭> [左文脈]       続きの予測 (生の出力と確率)
      tsumugi-cli type <打鍵>...                    セッションに打鍵を流す
          打鍵はローマ字か <space> <enter> <tab> <esc> <bs> <left> <right> <s-left> <s-right> <kata> <hira> <latin> <up> <down>
          <pick:表記> 候補選択中にその表記の候補まで Space で送る。自動の空白と先頭の空白の印 ␣ は比べない。なければ終了コード 1
      tsumugi-cli keys [コーパス]                   コーパスの読みを、句読点で区切った英字だけの打鍵列にする
      tsumugi-cli eval [-v] [--json] [コーパス]     先読みの省打鍵率と的中率を測る
          文書を頭から打ち、正しい先読みが 3 打鍵以上省けるときに Tab で受け入れる利用者を模す。
          先読みを見るのは打鍵のたびと確定直後。読み違いでも、正しい頭だけで 3 打鍵以上省けたものは「頭は使える」に数える
      tsumugi-cli proofread [--inject] <ファイル>   1 行 1 文の確定済みの文を順に書く想定で、直しの提案を出す
          出力: 行番号 <TAB> 確からしさの伸び <TAB> 直す前 <TAB> 直した後。1 文に複数あれば直したものとして続けて探す
          --inject: 各行の文末のかな・漢字の並びにある語を、同じ品詞のよく使われる同音語に 1 つ差し替え、
            見つけて元に戻せるかを測る (しきい値を決める用)。しきい値で絞る前の候補をすべて出す:
            clean  <行> <伸び> <自然さの伸び> <直す前→直した後>   手を加えていない文への候補 (出れば誤提案)
            inject <行> <仕込み> <伸び> <自然さの伸び> <ok|ng>     仕込んだ文への候補 (ok は元の文に戻る)
            inject <行> <仕込み> - - none                          候補なし
      tsumugi-cli score text|kana [-v] <文>...      文の自然さ (対数確率) を出す。-v でトークンごと
      tsumugi-cli grammar [--inject] [--typo|--typo-union] <ファイル>  書き損じの候補を出す
          --typo: 疑う場所を誤字検出モデルで決める。--typo-union: 今までの疑い方と合わせる
          --inject: 8 文字以上の文に、助詞の重複・助詞の取り違え・ひらがなの脱字・2〜4 文字の繰り返しを 1 つずつ仕込む
            clean  <行> <種類> <伸び> <直す前→直した後>                  手を加えていない文への候補 (伸び 2 以上)
            inject <行> <仕込みの種類> <仕込み> <種類> <伸び> <ok|ng> <直す前→直した後>  仕込んだ文への候補 (伸び 3 以上)
            inject <行> <仕込みの種類> <仕込み> - - none                 候補なし
      tsumugi-cli typo [--ids|--ranges] <ファイル>  誤字検出モデルで、1 行 1 文の誤りらしい箇所を出す
          --ids: トークン ID だけを出す (Python のトークナイザとの照合用)
      tsumugi-cli spacing <ファイル>...             半角と日本語の境目の空白を抜いて入れ直し、元の書き方と比べる
      tsumugi-cli learn-words <ファイル>...         日本語を含む行の英単語を語彙に読み込む (保存するのは単語と回数だけ)
      tsumugi-cli plan <打鍵列>...                  英字とかなの切り分けを見る (保存済みの語彙を使う)
      tsumugi-cli mixed [-v] <評価する文> <語彙を学ぶ文>...  英字まじりの入力の計測 (試作)
          評価する文を空白なしのローマ字の打鍵列に戻し (英単語どうしの空白は打つ)、英字とかなに切り分け直せるかを数える
      tsumugi-cli insights [データの場所]           入力記録を集計して build/insights に出す
      tsumugi-cli longform [--llm] [--no-learn]     Tools/eval/longform.py から呼ぶ
      tsumugi-cli quality                           Tools/eval/quality.py から呼ぶ
    環境変数:
      TSUMUGI_DICT, TSUMUGI_MODEL, TSUMUGI_TYPO_MODEL  辞書・LLM・誤字検出モデルの場所
      TSUMUGI_GPU=1                    llm で GPU を使う
      TSUMUGI_NO_LLM                   type と eval で LLM を使わない
      TSUMUGI_USER_MODEL=<学習ファイルの写し>  type でその学習内容と保存済みの英単語を使う (学習は止めて書き換えない)
      TSUMUGI_WORDS=notion,Tab         type でその語を知っているものとして英字まじりの入力を試す
      TSUMUGI_NO_SPACING               type で自動の空白を入れない
      TSUMUGI_EVAL_LEARN=1             eval で文書を順に書く 1 人の利用者を想定し、学習を持ち越す。warmup- で始まる文書は打つだけで数えない
      TSUMUGI_NO_HABIT                 eval で読みの傾向を使わない
      TSUMUGI_TOKEN_P, TSUMUGI_TOTAL_P eval の先読みのしきい値
      TSUMUGI_PROOF_GAIN, TSUMUGI_PROOF_TEXT  proofread の提案のしきい値 (確からしさの伸び・自然さの伸び)
      TSUMUGI_PLANT_ONLY=1             grammar で仕込んだ文だけを採点せずに出す (誤字検出モデル単体の計測用)
      MX_NOSYS                         mixed で同梱の英単語を使わない
      MX_LOWER                         mixed で英単語を小文字にして打つ
      MX_PREFIX                        mixed で日本語だけの句を 1 打鍵ずつ進め、途中で英字が出る回数も数える
    """

let args = Array(CommandLine.arguments.dropFirst())
let root = FileManager.default.currentDirectoryPath
let dictPath = ProcessInfo.processInfo.environment["TSUMUGI_DICT"] ?? root + "/build/system.dict"
let modelPath = ProcessInfo.processInfo.environment["TSUMUGI_MODEL"] ?? root + "/vendor/models/zenz-v3.2-small-Q5_K_M.gguf"

func ms(_ body: () -> Void) -> Double {
    let t = DispatchTime.now().uptimeNanoseconds
    body()
    return Double(DispatchTime.now().uptimeNanoseconds - t) / 1e6
}

guard let cmd = args.first, !["help", "-h", "--help"].contains(cmd) else {
    print(usage, terminator: "")
    exit(args.isEmpty ? 1 : 0)
}
let dict = try SystemDictionary(url: URL(fileURLWithPath: dictPath))
let converter = Converter(dictionary: dict)

func describe(_ c: Conversion) -> String {
    c.segments.map(\.surface).joined(separator: "|") + "  (\(c.cost))"
}

switch cmd {
case "convert":
    for reading in args.dropFirst() {
        var result: [Conversion] = []
        let t = ms { result = converter.convert(reading, nbest: 5) }
        print("\(reading)  [\(String(format: "%.1f", t))ms]")
        for c in result { print("   " + describe(c)) }
    }
case "llm":
    let useGPU = ProcessInfo.processInfo.environment["TSUMUGI_GPU"] == "1"
    guard let model = ZenzModel(path: modelPath, useGPU: useGPU) else { fatalError("model load failed") }
    let reading = args[1]
    let left = args.count > 2 ? args[2] : ""
    for round in 0..<2 {
        var out: String?
        let t = ms { out = model.convert(reading: reading + (round == 1 ? "" : ""), leftContext: left) { false } }
        let verified = out.flatMap { converter.match(reading: reading, surface: $0) }
        print("llm[\(round)]: \(out ?? "nil")  [\(String(format: "%.0f", t))ms]  verified: \(verified.map(describe) ?? "NO")")
    }
    print("dict: " + (converter.convert(reading).first.map(describe) ?? "nil"))
case "score":
    guard let model = ZenzModel(path: modelPath) else { fatalError("model load failed") }
    let verbose = args.contains("-v")
    let asReading = args[1] == "kana"
    for text in args.dropFirst(2) where text != "-v" {
        let r = model.score(text, as: asReading ? .reading : .text)
        let sum = r.reduce(Float(0)) { $0 + log($1.1) }
        print(String(format: "%8.2f  %6.2f  %2d  ", sum, sum / Float(max(1, r.count)), r.count) + text)
        if verbose { print("      " + r.map { "\($0.0)(\(String(format: "%.2f", $0.1)))" }.joined(separator: " ")) }
    }
case "proofread":
    guard let model = ZenzModel(path: modelPath) else { fatalError("model load failed") }
    if args.contains("--inject") {
        try ProofreadEval.inject(path: args[1], model: model, converter: converter)
    } else {
        try ProofreadEval.run(path: args[1], model: model, converter: converter)
    }
case "grammar":
    guard let model = ZenzModel(path: modelPath) else { fatalError("model load failed") }
    var detector: TypoDetector?
    if args.contains("--typo") || args.contains("--typo-union") {
        let dir = ProcessInfo.processInfo.environment["TSUMUGI_TYPO_MODEL"] ?? root + "/vendor/models/typo-detector"
        guard let d = TypoDetector(directory: URL(fileURLWithPath: dir)) else { fatalError("typo model load failed: \(dir)") }
        detector = d
    }
    try GrammarEval.run(path: args.dropFirst().first { !$0.hasPrefix("--") }!, model: model, inject: args.contains("--inject"), detector: detector, union: args.contains("--typo-union"))
case "typo":
    let dir = ProcessInfo.processInfo.environment["TSUMUGI_TYPO_MODEL"] ?? root + "/vendor/models/typo-detector"
    let path = args.dropFirst().first { !$0.hasPrefix("--") }!
    let lines = try String(contentsOfFile: path, encoding: .utf8).split(separator: "\n").map(String.init).filter { !$0.isEmpty }
    if args.contains("--ids") {
        let tok = try UnigramTokenizer(url: URL(fileURLWithPath: dir + "/tokenizer.json"))
        for line in lines { print(tok.encode(line).map { String($0.id) }.joined(separator: " ")) }
        break
    }
    var detector: TypoDetector?
    let load = ms { detector = TypoDetector(directory: URL(fileURLWithPath: dir)) }
    guard let detector else { fatalError("typo model load failed: \(dir)") }
    FileHandle.standardError.write("読み込み \(Int(load))ms\n".data(using: .utf8)!)
    var times: [Double] = []
    var flagged = 0
    for line in lines {
        var found: [TypoDetector.Finding] = []
        times.append(ms { found = detector.detect(line) })
        if !found.isEmpty { flagged += 1 }
        if args.contains("--ranges") {
            print(found.map { "\($0.characterRange.lowerBound)-\($0.characterRange.upperBound):\($0.label.rawValue)" }.joined(separator: " "))
            continue
        }
        let marks = found.map { "\($0.text):\($0.label.rawValue)(\(String(format: "%.2f", $0.probability)))" }
        print((found.isEmpty ? "  " : "◆ ") + line + (marks.isEmpty ? "" : "  " + marks.joined(separator: " ")))
    }
    times.sort()
    if !times.isEmpty {
        FileHandle.standardError.write("\(lines.count) 文中 \(flagged) 文に指摘  時間 (ms): 中央 \(String(format: "%.1f", times[times.count / 2]))  90% \(String(format: "%.1f", times[times.count * 9 / 10]))  最大 \(String(format: "%.1f", times.last!))\n".data(using: .utf8)!)
    }
case "spacing":
    var same = 0, added = 0, missed = 0
    for path in args.dropFirst() {
        for line in try String(contentsOfFile: path, encoding: .utf8).split(separator: "\n") {
            let chars = Array(line)
            func isSingleSpaceBetweenScripts(_ i: Int) -> Bool {
                guard chars[i] == " ", i > 0, i + 1 < chars.count else { return false }
                let before = chars[i - 1], after = chars[i + 1]
                return before != " " && after != " " && before.isASCII != after.isASCII
            }
            var stripped: [Character] = [], strippedIndicesAfterSpace = Set<Int>()
            for (i, c) in chars.enumerated() {
                if isSingleSpaceBetweenScripts(i) { strippedIndicesAfterSpace.insert(stripped.count); continue }
                stripped.append(c)
            }
            let out = Array(Spacing.spaced(String(stripped)))
            var j = 0
            for k in 0..<stripped.count {
                var got = false
                if j < out.count, out[j] == " ", stripped[k] != " " { got = true; j += 1 }
                j += 1
                guard k > 0, stripped[k - 1].isASCII != stripped[k].isASCII, stripped[k] != " ", stripped[k - 1] != " " else { continue }
                let want = strippedIndicesAfterSpace.contains(k)
                if want == got { same += 1 } else if got { added += 1 } else { missed += 1 }
            }
        }
    }
    print("境目 \(same + added + missed) か所: 元と同じ \(same)  元にない空白を入れた \(added)  元にある空白を入れなかった \(missed)")
case "learn-words":
    let lexicon = LatinLexicon(fileURL: LatinLexicon.defaultURL())
    let before = lexicon.count
    for path in args.dropFirst() {
        for line in try String(contentsOfFile: path, encoding: .utf8).split(separator: "\n") {
            for chunk in MixedEval.chunksBetweenSymbols(String(line)) where chunk.contains(where: { MixedEval.isJa($0.first!) }) {
                for w in chunk where MixedEval.isLetter(w.first!) { lexicon.learn(w) }
            }
        }
    }
    lexicon.save()
    print("語彙 \(before) → \(lexicon.count) 語  (\(LatinLexicon.defaultURL().path))")
case "plan":
    let seg = MixedSegmenter(converter: converter, lexicon: LatinLexicon(fileURL: LatinLexicon.defaultURL()))
    for raw in args.dropFirst() {
        let p = seg.plan(raw: raw, final: true)
        print(raw, "→", p.map { $0.pieces.map { ($0.isEnglish ? "[" + $0.text + "]" : $0.text) }.joined(separator: " ") } ?? "(英字なし)")
    }
case "mixed":
    let rest = args.dropFirst().filter { $0 != "-v" }
    try MixedEval.run(train: Array(rest.dropFirst()), test: rest[0], converter: converter, verbose: args.contains("-v"))
case "predict":
    guard let model = ZenzModel(path: modelPath) else { fatalError("model load failed") }
    let prefix = args.count > 1 ? args[1] : ""
    let left = args.count > 2 ? args[2] : ""
    var raw: [(String, Float)] = []
    let t = ms { raw = model.debugPredict(readingPrefix: prefix, leftContext: left) }
    print(raw.map { "\($0.0)(\(String(format: "%.2f", $0.1)))" }.joined(separator: " "), String(format: " [%.0fms]", t))
    let p = model.predict(readingPrefix: prefix, leftContext: left, habit: nil) { false }
    print("predict:", p.map { "\($0.reading) → \($0.surface ?? "-")  conf=\($0.confidence)" } ?? "nil")
case "type":
    let useLLM = ProcessInfo.processInfo.environment["TSUMUGI_NO_LLM"] == nil
    let model = useLLM ? ZenzModel(path: modelPath) : nil
    let userPath = ProcessInfo.processInfo.environment["TSUMUGI_USER_MODEL"]
    let user = UserModel(fileURL: userPath.map { URL(fileURLWithPath: $0) })
    user.isPaused = userPath != nil
    let session = Session(converter: Converter(dictionary: dict, userModel: user), userModel: user, neural: model)
    session.runsNeuralInline = true
    if userPath != nil {
        session.mixed = MixedSegmenter(converter: converter, lexicon: LatinLexicon(fileURL: LatinLexicon.defaultURL()))
    }
    if let words = ProcessInfo.processInfo.environment["TSUMUGI_WORDS"] {
        let lexicon = LatinLexicon(fileURL: nil)
        for w in words.split(separator: ",") { lexicon.learn(String(w), weight: 2) }
        session.mixed = MixedSegmenter(converter: converter, lexicon: lexicon)
    }
    session.autoSpacing = ProcessInfo.processInfo.environment["TSUMUGI_NO_SPACING"] == nil
    session.onCommit = { print("  ⏎ commit: \($0)") }
    func show() {
        let v = session.view
        var line = "  [" + v.segments.enumerated().map { $0.offset == v.focus ? "【\($0.element)】" : $0.element }.joined(separator: "|") + "]"
        if let g = v.ghost { line += "   ⇥ \(g.text) (\(g.source))" }
        if !v.candidates.isEmpty { line += "   候補: " + v.candidates.prefix(9).enumerated().map { ($0.offset == v.candidateIndex ? "*" : "") + $0.element }.joined(separator: " ") }
        let latinBeyondFirstPage = v.candidates.enumerated().dropFirst(9).filter { $0.element.contains(where: { $0.isASCII && $0.isLetter }) }
        if !latinBeyondFirstPage.isEmpty { line += "  … 全 \(v.candidates.count) 件、英字: " + latinBeyondFirstPage.map { "\($0.offset + 1)番目 \($0.element)" }.joined(separator: ", ") }
        print(line)
    }
    let named: [String: Key] = ["<space>": .space, "<enter>": .enter, "<tab>": .tab, "<esc>": .escape, "<bs>": .backspace,
                                "<left>": .left, "<right>": .right, "<s-left>": .shiftLeft, "<s-right>": .shiftRight,
                                "<kata>": .katakana, "<hira>": .hiragana, "<latin>": .latin, "<up>": .up, "<down>": .down]
    for token in args.dropFirst() {
        if token.hasPrefix("<pick:"), token.hasSuffix(">") {
            func bare(_ t: String) -> String { t.filter { $0 != " " && $0 != "␣" } }
            let want = bare(String(token.dropFirst(6).dropLast()))
            func current() -> String? {
                let v = session.view
                return v.candidates.indices.contains(v.candidateIndex) ? bare(v.candidates[v.candidateIndex]) : nil
            }
            var n = 0
            while current() != want, n < 200 { session.handle(.space); n += 1 }
            print(token)
            show()
            if current() != want { print("  ✗ 候補に \(want) がない"); exit(1) }
            continue
        }
        if let k = named[token] {
            let t = ms { session.handle(k) }
            print("\(token) [\(String(format: "%.0f", t))ms]")
            show()
        } else {
            var worst = 0.0
            for c in token { worst = max(worst, ms { session.handle(.char(c)) }) }
            print("\(token) [max \(String(format: "%.0f", worst))ms/key]")
            show()
        }
    }
case "keys":
    let path = args.count > 1 ? args[1] : root + "/Tools/eval/corpus.tsv"
    for line in try String(contentsOfFile: path, encoding: .utf8).split(separator: "\n") where !line.hasPrefix("#") {
        let cols = line.split(separator: "\t")
        guard cols.count == 2 else { continue }
        for part in Romaji.keys(for: String(cols[1])).split(whereSeparator: { !($0.isASCII && $0.isLetter) }) where part.count >= 2 {
            print(part)
        }
    }
case "insights":
    let support = UserModel.defaultURL().deletingLastPathComponent()
    try Insights.run(dataDirectory: args.count > 1 ? URL(fileURLWithPath: args[1]) : support,
                     outDirectory: URL(fileURLWithPath: root + "/build/insights"), converter: converter)
case "longform":
    let withLLM = args.contains("--llm")
    let model = withLLM ? ZenzModel(path: modelPath) : nil
    if withLLM && model == nil { exit(1) }
    try Longform.run(dictionary: dict, neural: model, learn: !args.contains("--no-learn"))
case "quality":
    try Quality.run(dictionary: dict, corpus: root + "/Tools/eval/corpus-habit.tsv")
case "eval":
    let json = args.contains("--json")
    let rest = args.dropFirst().filter { $0 != "-v" && $0 != "--json" }
    let docs = try PredictionEval.load(rest.first ?? root + "/Tools/eval/corpus.tsv")
    let model = ProcessInfo.processInfo.environment["TSUMUGI_NO_LLM"] == nil ? ZenzModel(path: modelPath) : nil
    let env = ProcessInfo.processInfo.environment
    if let v = env["TSUMUGI_TOKEN_P"].flatMap(Float.init) { model?.predictionTokenThreshold = v }
    if let v = env["TSUMUGI_TOTAL_P"].flatMap(Float.init) { model?.predictionThreshold = v }
    var ev = PredictionEval()
    ev.verbose = !json && args.contains("-v")
    var total = PredictionEval.Tally()
    let learns = env["TSUMUGI_EVAL_LEARN"] != nil
    let shared = UserModel(fileURL: nil)
    for doc in docs {
        let warmup = doc.name.hasPrefix("warmup-")
        if warmup && !learns { continue }
        let user = learns ? shared : UserModel(fileURL: nil)
        user.isPaused = !learns
        let session = Session(converter: Converter(dictionary: dict, userModel: user), userModel: user, neural: warmup ? nil : model)
        session.runsNeuralInline = true
        session.usesHabit = env["TSUMUGI_NO_HABIT"] == nil
        if ev.verbose && !warmup { print(doc.name) }
        var quiet = ev
        if warmup { quiet.verbose = false }
        let t = quiet.run(doc, session: session)
        if warmup { continue }
        total.add(t)
        if !json { print(doc.name.padding(toLength: 16, withPad: " ", startingAt: 0), t.line) }
    }
    if json {
        let report = ["base": total.baseKeys, "keys": total.keys, "shown": total.shown, "accepted": total.accepted,
                      "wrong": total.wrong + total.wrongSurface, "misconverted": total.misconverted,
                      "model": model == nil ? 0 : 1]
        FileHandle.standardOutput.write(try JSONEncoder().encode(report))
    } else {
        print("合計".padding(toLength: 16, withPad: " ", startingAt: 0), total.line)
    }
default:
    FileHandle.standardError.write("unknown command: \(cmd)\n\(usage)".data(using: .utf8)!)
    exit(1)
}
