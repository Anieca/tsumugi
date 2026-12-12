# spec — Lean で書いた振る舞いの仕様

Swift の実装の一部を Lean に写し、性質を証明する。実装とのずれは、ここから書き出した期待値を
Swift のテストが読んで突き合わせて見つける。

| ファイル | 中身 |
|---|---|
| `TsumugiSpec/Table.lean` | ローマ字 → かな の表 (`RomajiTable`) |
| `TsumugiSpec/Composer.lean` | 打鍵 → かな + 打ちかけ (`Composer`) のモデル |
| `TsumugiSpec/Proofs.lean` | Composer について証明した性質 (先頭のコメントに一覧) |
| `TsumugiSpec/Session.lean` | 入力セッション (`Session`) のキーの扱い。変換の結果は持たず、読みだけを追う |
| `TsumugiSpec/SessionProofs.lean` | Session について証明した性質 (先頭のコメントに一覧) |
| `TsumugiSpec/Pins.lean` | 英字の区間の指定 (英数キー・かなの文節に出す英字の候補) の出し入れと、証明した性質 (候補で選ぶ ≡ 英数キーで指定する、など。先頭のコメントに一覧) |
| `GenVectors.lean` | 期待値 `vectors/composer.json`・`vectors/session.json` を書き出す |

```sh
brew install elan-init   # 初回だけ
make spec                # 証明を検査し、期待値を書き出す
swift test --filter 'ComposerSpecTests|SessionSpecTests'
```

Pins のモデルは証明だけで、期待値は書き出さない。どの区間が候補に出るかは辞書と単語表に依り、モデルでは決まらないため。
実装との突き合わせは `LatinFallbackTests.testChoosingEqualsLatinKey` が、実際の打鍵 (英数キーと候補の選択) で行う。

Session の突き合わせは、変換の結果 (表記・文節の切り方・候補) が辞書と学習に依るので、読みの上で見える振る舞いだけを比べる:
状態 (入力中・候補選択中)、見えている文節の読み、キーを受け取ったか、確定した読み。
先読み・英字まじりの切り分け・LLM は切ってある。残しておいた変換を Backspace で 1 字ずつ消す動きは表記の字数に依るので、モデルにしていない。

`Romaji.swift`・`Session.swift` のキーの扱いを変えたら、同じ変更をモデルに入れて `make spec` し、期待値もコミットする。
片方だけ変えると `ComposerSpecTests` が落ちる。CI は証明が通ることと、期待値がモデルと一致していることを確かめる。
