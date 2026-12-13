#!/bin/sh
# 毎日の自走を、この Mac の claude CLI で手で回す: sh scripts/daily.sh   (ふだんは作業セッションが同じ手順を回す。CLAUDE.md)
# 集計に変化がある場合だけ、修正前後の成績を比較する。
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
sh scripts/daily-precheck.sh; pre=$?
[ "$pre" = 0 ] || [ "$pre" = 4 ] || exit 0

# 長く使えるトークンをキーチェーンに置いてあれば使う (claude setup-token で作り、
# security add-generic-password -s tsumugi-daily-claude -a "$USER" -w で保存する)。なければ claude のログインを使う
token=$(security find-generic-password -s tsumugi-daily-claude -a "$USER" -w 2>/dev/null || true)
[ -n "$token" ] && export CLAUDE_CODE_OAUTH_TOKEN="$token"

case "$pre" in
  0) task=$(cat Tools/daily/prompt.md) ;;
  4) task="main の CI 失敗を修正し、release スキルで patch 版を公開してください。日次の分析とリファクタリングは行いません。" ;;
esac
claude -p "$task" \
  --permission-mode acceptEdits \
  --allowedTools "Read" "Edit" "Write" "Glob" "Grep" "TodoWrite" \
    "Bash(git:*)" "Bash(gh:*)" "Bash(swift:*)" "Bash(make:*)" "Bash(lake:*)" "Bash(cd:*)" \
    "Bash(sh scripts/release.sh:*)" "Bash(sh scripts/release-check.sh:*)" "Bash(sh scripts/ci-status.sh:*)" \
    "Bash(python3 Tools/refactor/comments.py:*)" "Bash(python3 Tools/refactor/inventory.py:*)" \
    "Bash(python3 Tools/insights/guard.py:*)" "Bash(python3 Tools/release/check.py:*)" "Bash(python3 Tools/release/bump.py:*)" \
    "Bash(.build/release/tsumugi-cli:*)" "Bash(ls:*)" "Bash(cat:*)" "Bash(head:*)" "Bash(tail:*)" \
    "Bash(grep:*)" "Bash(wc:*)" "Bash(diff:*)" "Bash(mkdir:*)" \
  --output-format text
status=$?
if [ "$status" != 0 ]; then
  echo "claude が失敗した。ログインが切れているなら、ターミナルで claude を開いて /login するか、上のトークンを置き直す"
elif [ "$pre" = 0 ]; then
  sh scripts/daily-precheck.sh --done
fi
echo "== $(date) 終了 (claude の終了コード $status)"
