# tsumugi で作業する Claude へ

依頼された変更は、判断も含めて **リリースまで自分でやりきる**。持ち主はリリースノートで変更に気づき、気になったときだけ戻す。
途中で確認を求めて止まらない。止まってよいのは、下の「人に戻すもの」に当たるときだけ。

## 判断の原則

- **自分で決めてよい:** 上位の候補 (変換の 1〜3 番目) を変えない変更。候補の後ろへの追加、表示、速さ、内部の作り、テスト、文書。
- **迷ったら:** 元に戻しやすく、いまの振る舞いを変えない側を選ぶ。決めたことと理由を、CHANGELOG の Unreleased の「### 判断」に 1 行ずつ書く
  (「〜にした。理由は〜」)。これがそのままリリースノートに載る。
- **上位の候補を変える変更:** 目的に照らして必要なら自分で決めてよい。`make release-check` の比較 (前の版との差分) を見て、
  変わった例と理由を「### 判断」に書き、`RELEASE_CHECK_ALLOW_TOP=1 make release-check` で通す。
- **人に戻すもの (ここだけは止まって、理由と選択肢を書いて聞く):**
  - 学習内容 (`~/Library/Application Support/Tsumugi/` の user_model.json・latin_words.json) や辞書を壊したり、読めなくしたりしうる変更
  - 互換性を壊す変更 (学習データの形式、設定の意味、インストール・更新の手順)
  - 版の番号の大きな上げ (1.0.0 にするなど)

## 完了の条件

`make release-check` が、いまの中身で通っていること。中身:

1. `swift test`
2. Lean の証明 (`spec/`) と、モデルから書き出した期待値がコミットしたものと同じこと
3. 打鍵シナリオ (`Tools/release/scenarios.tsv`。プレイグラウンドで手で確かめる代わり)。振る舞いを足したらシナリオも足す
4. 前の版 (最新のタグ) との候補の比較。上位 3 つと文節の切り方が変わっていないこと
5. 速さ

結果は `build/release-check/report.md`。Stop フック (`.claude/settings.json` → `scripts/stop-check.sh`) は、コード・テスト・仕様を
変えたのに release-check が通っていないうちはターンを終えさせない。

## リリース

`.claude/skills/release/SKILL.md` の手順で出す (版を決める → docs/releases.html の記事 → `sh scripts/release.sh <版>`)。
出したら、版・GitHub Release の URL・リリースノートの本文を報告する。前の版に戻すのは `sh scripts/rollback.sh <版>`。

## 書き方

- コミット・CHANGELOG・docs は日本語。CHANGELOG は「〜にした」「〜を直した」の常体で、使う人から見えることを書く。
- 仕様を Lean に写してある部分 (`Romaji.swift`・`Session.swift` のキーの扱い、英字の区間の指定) を変えたら、`spec/` も合わせる (spec/README.md)。
