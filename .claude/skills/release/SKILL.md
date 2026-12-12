---
name: release
description: tsumugi の新しい版を出す。release-check を通し、版を決め、リリースノートの記事を書き、版のコミットを push して、CI が緑になって GitHub Actions がタグと GitHub Release を作るのを確かめ、この Mac へのインストールまで行う。「リリースして」「版を出して」、または依頼された変更が仕上がって release-check が通ったときに使う。前の版に戻す手順も含む。
---

# 版を出す

1. 変更を main にコミットし、CHANGELOG の Unreleased を書いて `make release-check` を通す。swift の動かないクラウドの作業
   セッションでは、変更を push して `sh scripts/ci-status.sh --wait` で CI が緑になるのを確かめる。
2. 版を決める。1.0 までは、できることが増えた・操作感が変わった・破壊的変更を含む → minor、直しただけ → patch。
3. `docs/releases.html` の先頭に、その版の記事を前の版の記事と同じ形で足す。見出しは「この版でいちばん伝えたいこと」、本文は
   何が変わりどう使うかを 2〜3 文、項目の印は `kind new` 新機能 / `kind chg` 改善・破壊的変更 / `kind fix` 修正。
4. `sh scripts/release.sh <版>` (クラウドでは `--cloud` を付ける)。前提が欠けていれば理由を出して止まるので、直して流し直す。
   コードと版のコミットを push して CI が緑になるのを待つ。タグと GitHub Release は、版のコミットで CI が緑になったときに
   Actions の Release ワークフロー (`scripts/publish-release.sh`) が作り、release.sh はそれを待つ。赤なら版は出ずに止まる。そのときは落ちたジョブのログを読んで直す
   (`gh api repos/Anieca/tsumugi/actions/runs/<id>/jobs` で落ちたジョブを探し、`gh api repos/Anieca/tsumugi/actions/jobs/<id>/logs`)。
5. 版・GitHub Release の URL・本文 (`build/release-check/notes-v<版>.md`)・緑になった CI の URL を報告する。

前の版に戻すのは `sh scripts/rollback.sh <版>` (この Mac の入力メソッドだけ)。公開した変更を取り下げるなら `git revert` して patch 版を出す。
