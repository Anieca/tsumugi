#!/bin/sh
set -u
usage() {
  echo "使い方: sh scripts/daily.sh"
  echo "  日次処理 (CLAUDE.md の「日次処理」) を、この Mac の claude CLI で手で回す。ふだんは作業セッションが同じ手順を回す"
  echo "  事前チェック (scripts/daily-precheck.sh) が 0 なら Tools/daily/prompt.md を、4 なら CI の修正を claude -p に渡す。ほかの終了コードでは何もしない"
  echo "  ログは ~/Library/Logs/tsumugi-daily/。同時に 1 つしか動かない"
  echo "  キーチェーンに長く使えるトークンがあれば使う。作り方: claude setup-token のあと"
  echo "    security add-generic-password -s tsumugi-daily-claude -a \"\$USER\" -w"
  echo "  なければ claude のログインを使う"
}
case "${1:-}" in
  "") ;;
  --help|-h) usage; exit 0 ;;
  *) usage; exit 2 ;;
esac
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
  echo "claude が失敗した。ログインが切れているなら、ターミナルで claude を開いて /login するか、トークンを置き直す (sh scripts/daily.sh --help)"
elif [ "$pre" = 0 ]; then
  sh scripts/daily-precheck.sh --done
fi
echo "== $(date) 終了 (claude の終了コード $status)"
