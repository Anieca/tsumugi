毎日の自走の時間です。このリポジトリの CLAUDE.md に従い、確認を求めずに最後まで進めてください。

0. `sh scripts/ci-status.sh` で main の CI を確かめる。緑でなければ、落ちたジョブのログを読んで直し、release スキルで patch 版を出して、
   4 の報告をして終える (1〜3 はしない)。
1. `.claude/skills/insights/SKILL.md` の手順で、入力ログの分析結果 (build/insights/summary.json と、その日の .md) から
   改善点を 1 つ選んで直す。
2. `.claude/skills/refactor/SKILL.md` の手順で、定期リファクタリングを 1 回分進める。
3. 1 と 2 の変更を、`.claude/skills/release/SKILL.md` の手順で 1 つの版にまとめて出す。変更がなければ出さない。
4. 最後に、次の形で 1 段落の報告を出力する: 出した版と GitHub Release の URL (なければ「出していない」)、main の CI の状態、直した改善点 (型と件数だけ)、
   コメントの数の変化、判断したこと。
