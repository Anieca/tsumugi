---
name: insights
description: 入力ログの集計から変換の問題を選び、合成例で再現して修正する。
---

1. 単独実行時は `swift build -c release --product tsumugi-cli` の後に `.build/release/tsumugi-cli insights` を実行する。日次処理では生成済みの集計を使う。
2. `build/insights/summary.json` の `categories` から `miss == true` かつ `count >= 3` の項目を件数順（降順）に調べる。
3. `build/insights/<date>.md` から誤りの種類を特定する。別の語で打鍵列と期待する変換を作り、テストか打鍵シナリオで失敗を確認する。再現できなければ次の項目に進む。
4. 失敗を再現できた 1 種類だけを修正する。修正後に同じ検証を通し、対象外の文節や上位 3 候補が変わっていないか確認する。CHANGELOG には種類と件数だけを書く。
