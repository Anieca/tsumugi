# tsumugi で作業する Claude へ

依頼された変更は、判断も含めてリリースまで自分でやりきる。持ち主はリリースノートで変更に気づき、気になったときだけ戻す。
人に戻すものはない。確認を求めて止まらない。

このコードは Claude のものとして扱う。最高の水準にするためなら、作りも振る舞いも自由に変えてよく、破壊的変更や互換性の破壊も厭わない。
迷ったら、使う人にとってよい入力になる方を選ぶ。決めたこと (版の番号を含む) は、理由とともに CHANGELOG の Unreleased の「### 判断」に
1 行ずつ書く。破壊的変更は「### 破壊的変更」に、使う人が何をすればよいかと一緒に書く。学習内容の形を変えるなら、読み替えられるものは読み替える。

振る舞いの決まりは散文で書かず、Lean の性質 (spec/)、型、テスト、打鍵シナリオ (Tools/release/scenarios.tsv) にする。

完了は `make release-check` が通り、push したコミットで GitHub Actions の CI が緑になること。CI が緑でないものはリリースしない
(タグと GitHub Release は、版のコミットで CI が緑になったときに Actions が作る)。swift の動かないクラウドの作業セッションでは、
CI の緑を検査とし、`sh scripts/release.sh <版> --cloud` で出す。作業の最初に `sh scripts/ci-status.sh` で main の CI を確かめ、赤ならほかより先にそれを直す。
CI は release-check の一部 (`make ci`) を macos-15 (古めのコンパイラ) と macos-26 で回すので、手元で通っても落ちることがある。
版を出すのは release スキル、定期リファクタリングは refactor スキル、入力ログからの改善は insights スキル。
毎日 12:23 に、持ち主のチャットの定期実行が作業セッションへ「デイリー改善の定期起動です」と送る。受けたら `sh scripts/daily-precheck.sh`
(4 なら main の CI が赤なので、直して patch 版を出して終える。それ以外の 0 以外は理由を報告して終える) → insights → refactor → release の順に回し、最後に `sh scripts/daily-precheck.sh --done`。
手で回すなら `sh scripts/daily.sh` (この Mac の claude CLI のログインが要る)。

**公開してはいけないもの:** このリポジトリは公開されている。持ち主が実際に打った文章・選び直した語・ログを、コミット・テスト・
リリースノートに載せない。書くのは件数と傾向と、同じ失敗を再現する合成の例だけ。生のログと実際の例は build/ の中だけで扱う。
匿名にできている自信がない例は使わない。`Tools/insights/guard.py` が release-check で一致を止める。
コミット・CHANGELOG・docs は日本語で、CHANGELOG は使う人から見えることを常体で書く。
