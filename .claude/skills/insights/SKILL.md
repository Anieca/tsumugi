---
name: insights
description: 持ち主の入力ログを分析して、変換の改善点を GitHub の issue にし、未解決の issue を 1 つ直す。毎日の自走 (scripts/daily.sh) から使う。「入力ログを分析して」「insights を回して」でも起動する。
---

# 入力ログから改善する

ログはこの Mac の `~/Library/Application Support/Tsumugi/` にある: `user_model.json` (選び直した語・確定の履歴)、`latin_words.json`
(英字にされたのをかなに直した回数)、`writing/*.jsonl` (書いた記録。入力メニューで有効にしたときだけ)。`context-probe.log` は
入力先の文章を読めているかの調査用で、他のアプリの本文が入るので使わない。

1. `.build/release/tsumugi-cli insights` で分析する。種類ごとの件数が `build/insights/summary.json`、実際の例がその日の
   `build/insights/<日付>.md` に出る。どちらも build/ の中で、公開しない。
2. **改善点とみなすもの:** 種類ごとに 3 件以上あり、いまの版でも辞書の 1 番目が持ち主の選んだ表記と違うもの。種類は summary.json の
   category (同音の取り違え・辞書にない語・カタカナ・英字の誤判定・確定直後の打ち直し)。件数が前回より減った種類は起票しない。
3. **起票:** 同じ category の未解決の issue (`gh issue list --label insights`) がなければ、`build/insights/issue-<category>.md` に本文を書き、
   `sh scripts/file-issue.sh "[<category>] <題>" <本文>` で起票する。本文は、失敗の型・件数と傾向・同じ型を再現する**合成の例**
   (打鍵列と期待する変換。`tsumugi-cli type` で実際に再現することを確かめる)・直し方の見立て。実際の例は書かない。
   合成の例が作れない、または匿名にできている自信がないときは起票しない。
4. **直す:** 未解決の insights の issue のうち古いものを 1 つ選び、合成の例をテスト (または打鍵シナリオ) にして落ちるのを確かめてから直す。
   直せたら CHANGELOG に `(#番号)` を付けて書き、版を出したあと `gh issue close <番号> --comment "v<版> で直した"`。
   直せない・直すと上位の候補が広く変わって損が大きいと判断したら、理由を issue にコメントして次の日に回す。
