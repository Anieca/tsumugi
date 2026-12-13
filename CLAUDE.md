# Tsumugi の開発手順

- 作業前に `sh scripts/ci-status.sh --wait` を実行する。終了コード 1 なら main の CI を先に修正する。それ以外の異常終了は理由を報告して止める。
- 入力の仕様は `spec/` の Lean モデルと Swift の照合テスト、または `Tests/` と `Tools/release/scenarios.tsv` で検証する。学習データの形式を変える場合は旧形式の読み込みもテストする。
- 検証と公開は release スキルに従う。コミット、CHANGELOG、docs は日本語で書く。

## 公開できる情報

入力ログ、実際の入力文、選び直した語をコミット、テスト、報告に含めない。分析結果は `build/` 内に置く。公開できるのは集計値、傾向、実データを使わずに作った再現例だけ。

## 日次処理

「デイリー改善の定期起動です」を受けたら `sh scripts/daily-precheck.sh` を実行する。通常の作業前チェックは不要。

| 終了コード | 処理 |
|---|---|
| 0 | `Tools/daily/prompt.md` を実行し、完了後に `sh scripts/daily-precheck.sh --done` |
| 4 | main の CI を修正し、release スキルで patch 版を公開して終了 |
| その他 | 理由を報告して終了 |

手動実行は `sh scripts/daily.sh`。事前チェックと完了記録はスクリプトが行う。
