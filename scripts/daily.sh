#!/bin/sh
# 毎日の自走 (launchd から呼ぶ): 入力ログの分析 → 直す、定期リファクタリング、リリース。
# ログは ~/Library/Logs/tsumugi-daily/。同時に 1 つしか動かない。前回の変更がまだ出ていなければ何もしない。
set -u
REPO=$(cd "$(dirname "$0")/.." && pwd)
LOGDIR="$HOME/Library/Logs/tsumugi-daily"
mkdir -p "$LOGDIR"
LOG="$LOGDIR/$(date +%Y-%m-%d-%H%M).log"
exec >>"$LOG" 2>&1
export PATH="/opt/homebrew/bin:$HOME/.local/bin:$HOME/.elan/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"

LOCK="${TMPDIR:-/tmp}/tsumugi-daily.lock"
mkdir "$LOCK" 2>/dev/null || { echo "$(date) ほかの実行が動いているので終える"; exit 0; }
trap 'rmdir "$LOCK"' EXIT INT TERM

cd "$REPO"
echo "== $(date) 開始 ($REPO)"
[ "$(git branch --show-current)" = main ] || { echo "main にいないので何もしない"; exit 0; }
git fetch -q origin
[ -z "$(git status --porcelain --untracked-files=no)" ] || { echo "コミットしていない変更が残っている (前回の変更がまだ出ていない) ので何もしない"; exit 0; }
git merge --ff-only -q origin/main || { echo "origin/main を取り込めないので何もしない"; exit 0; }
TAG=$(git describe --tags --abbrev=0)
if [ -n "$(git log --oneline "$TAG"..HEAD -- Sources Tests spec Tools scripts Makefile Package.swift)" ]; then
  echo "$TAG のあとに、まだ出していない変更があるので何もしない"; exit 0
fi

swift build -c release --product tsumugi-cli > /dev/null
.build/release/tsumugi-cli insights > /dev/null
comments=$(python3 Tools/refactor/comments.py check | sed -n 's/.*合計 \([0-9]*\) .*/\1/p')
summary=$(shasum build/insights/summary.json | cut -d' ' -f1)
if [ "${comments:-0}" = 0 ] && [ "$summary" = "$(cat build/insights/last-summary 2>/dev/null)" ]; then
  echo "やることがない (コメントなし・前回から分析に変化なし) ので終える"; exit 0
fi

# 長く使えるトークンをキーチェーンに置いてあれば使う (claude setup-token で作り、
# security add-generic-password -s tsumugi-daily-claude -a "$USER" -w で保存する)。なければ claude のログインを使う
token=$(security find-generic-password -s tsumugi-daily-claude -a "$USER" -w 2>/dev/null || true)
[ -n "$token" ] && export CLAUDE_CODE_OAUTH_TOKEN="$token"

claude -p "$(cat Tools/daily/prompt.md)" \
  --permission-mode acceptEdits \
  --allowedTools "Read" "Edit" "Write" "Glob" "Grep" "TodoWrite" \
    "Bash(git:*)" "Bash(gh:*)" "Bash(swift:*)" "Bash(make:*)" "Bash(lake:*)" "Bash(cd:*)" \
    "Bash(sh scripts/release.sh:*)" "Bash(sh scripts/release-check.sh:*)" \
    "Bash(python3 Tools/refactor/comments.py:*)" "Bash(python3 Tools/refactor/inventory.py:*)" \
    "Bash(python3 Tools/insights/guard.py:*)" "Bash(python3 Tools/release/check.py:*)" "Bash(python3 Tools/release/bump.py:*)" \
    "Bash(.build/release/tsumugi-cli:*)" "Bash(ls:*)" "Bash(cat:*)" "Bash(head:*)" "Bash(tail:*)" \
    "Bash(grep:*)" "Bash(wc:*)" "Bash(diff:*)" "Bash(mkdir:*)" \
  --output-format text
status=$?
if [ "$status" = 0 ]; then
  shasum build/insights/summary.json | cut -d' ' -f1 > build/insights/last-summary
else
  echo "claude が失敗した。ログインが切れているなら、ターミナルで claude を開いて /login するか、上のトークンを置き直す"
fi
echo "== $(date) 終了 (claude の終了コード $status)"
