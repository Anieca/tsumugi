---
name: release
description: Tsumugi を GitHub Releases で公開し、この Mac にインストールする。
---

1. 1.0 未満では機能追加、操作の変更、破壊的変更は minor、それ以外は patch を上げる。
2. CHANGELOG の Unreleased に利用者から見た変更を常体で書く。「### 判断」にバージョンの選定理由と設計上の判断を箇条書きで残す。互換性を失う場合は「### 破壊的変更」に移行手順を書く。
3. `docs/releases.html` の先頭に記事を追加する。GitHub Release にも同じ本文が掲載される。
   - 入力や設定が変わる場合は v0.9.0 の形式を使う。見出しに変更点、各項目に操作と結果を書く。破壊的変更は「破壊的変更」と明記し、移行手順を添える。
   - 開発作業だけの場合は v0.9.7 の形式で変更点を 1 文にまとめる。背景や判断は CHANGELOG に残す。
4. コードの変更を main にコミットし、`make release-check` が通った状態で `sh scripts/release.sh <バージョン番号>` を実行する。番号に v は付けない。CI 成功後、GitHub Actions がタグと GitHub Release を作成する。失敗時は出力を確認し、CI の失敗は該当ジョブのログから原因を調べる。
   Swift が使えないクラウドでは、変更を push して CI の成功を確認し、`sh scripts/release.sh <バージョン番号> --cloud` を実行する。変換処理の変更は Mac で検証する。
5. バージョン、GitHub Release と CI の URL、`build/release-check/notes-v<バージョン番号>.md` の内容を報告する。

この Mac だけ前のバージョンに戻すには `sh scripts/rollback.sh <バージョン番号>` を使う。公開済みの変更を取り消す場合は `git revert` 後に patch 版を公開する。
