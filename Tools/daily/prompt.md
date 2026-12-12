毎日の自走の時間です。このリポジトリの CLAUDE.md に従い、確認を求めずに最後まで進めてください。

1. `.claude/skills/insights/SKILL.md` の手順で、入力ログの分析結果 (build/insights/summary.json と、その日の .md) から issue を起票し、
   未解決の insights の issue を 1 つ直す。
2. `.claude/skills/refactor/SKILL.md` の手順で、定期リファクタリングを 1 回分進める。
3. 1 と 2 の変更を、`.claude/skills/release/SKILL.md` の手順で 1 つの版にまとめて出す。変更がなければ出さない。
4. 最後に、次の形で 1 段落の報告を出力する: 出した版と GitHub Release の URL (なければ「出していない」)、起票・解決した issue の URL、
   コメントの数の変化、判断したこと。
