# spec — Lean で書いた振る舞いの仕様

Swift の実装の一部を Lean に写して性質を証明し、モデルから書き出した期待値 (`vectors/`) を Swift のテストが読んで突き合わせる。
証明した性質は各ファイルの先頭にある。`brew install elan-init` のあと `make spec`。
