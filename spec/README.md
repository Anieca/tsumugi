# spec — Lean で書いた振る舞いの仕様

Swift の実装の一部を Lean に写し、性質を証明する。実装とのずれは、ここから書き出した期待値を
Swift のテストが読んで突き合わせて見つける。

| ファイル | 中身 |
|---|---|
| `TsumugiSpec/Table.lean` | ローマ字 → かな の表 (`RomajiTable`) |
| `TsumugiSpec/Composer.lean` | 打鍵 → かな + 打ちかけ (`Composer`) のモデル |
| `TsumugiSpec/Proofs.lean` | 証明した性質 (先頭のコメントに一覧) |
| `GenVectors.lean` | 期待値 `vectors/composer.json` を書き出す |

```sh
brew install elan-init   # 初回だけ
make spec                # 証明を検査し、期待値を書き出す
swift test --filter ComposerSpecTests
```

`Romaji.swift` を変えたら、同じ変更をモデルに入れて `make spec` し、期待値もコミットする。
片方だけ変えると `ComposerSpecTests` が落ちる。CI は証明が通ることと、期待値がモデルと一致していることを確かめる。
