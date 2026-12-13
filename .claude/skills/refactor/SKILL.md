---
name: refactor
description: 仕様を検証するテストを追加し、重複する説明を削除する。
---

1. `python3 Tools/refactor/inventory.py` と `python3 Tools/refactor/comments.py list` で対象を選ぶ。
2. 名前やコードから分かる説明は削除する。入力の仕様は既存の検証を確認し、足りない場合だけ Lean の性質、型、テスト、打鍵シナリオのいずれかを追加する。検証が通ってから説明を削除する。
3. OS やライブラリの制約は `// 外部:`、測定値の根拠は `// 根拠:` で残す。コメントを減らしたら `python3 Tools/refactor/comments.py ratchet` を実行する。
4. 文書量が前回より増えた場合は、過去の変更 1〜2 件で指示の効果を比較する。各変更の親コミットから「全文」「CLAUDE.md のみ」「CLAUDE.md 1 行」の各条件を別の worktree で 3 回ずつ `claude -p` に実行させる。元の変更のテスト結果と匿名化した差分を `claude -p --model sonnet` で 10 点満点で採点する。中央値の差が 2 点未満なら短い方を残す。
5. 検証に移した仕様、削除した説明、コメント数の変化、比較した場合はその結果を CHANGELOG の「### 判断」に書く。`python3 Tools/refactor/inventory.py --record` で記録する。
