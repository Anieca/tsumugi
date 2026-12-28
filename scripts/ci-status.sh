#!/bin/sh
set -u
cd "$(dirname "$0")/.."
SUCCESS=0 FAILURE=1 RUNNING=2 NOT_STARTED=3 UNREACHABLE=4 OTHER=5
START_WAIT=300 MAX_WAIT=7200
WAIT=0
case "${1:-}" in
  --wait) WAIT=1; shift ;;
  -h|--help)
    echo "使い方: sh scripts/ci-status.sh [--wait] [<コミット>]  (コミットを省くと origin/main の先頭)"
    echo "終了コード: $SUCCESS 成功 / $FAILURE 失敗 / $RUNNING 実行中 / $NOT_STARTED 未実行 / $UNREACHABLE 取得失敗 / $OTHER キャンセルなど"
    exit 0 ;;
esac
if [ -n "${1:-}" ]; then
  SHA=$(git rev-parse "$1") || exit $UNREACHABLE
else
  git fetch -q origin main || exit $UNREACHABLE
  SHA=$(git rev-parse origin/main) || exit $UNREACHABLE
fi
REPO=$(git remote get-url origin | sed -E 's#^(https://github.com/|git@github.com:)##; s#\.git$##')

status() {
  gh api "repos/$REPO/actions/workflows/ci.yml/runs?head_sha=$SHA&per_page=20" \
    --jq '.workflow_runs | sort_by(.created_at) | last | if . == null then "none" else "\(.status) \(.conclusion // "-") \(.html_url) \(.id)" end' 2>/dev/null
}

start=$(date +%s)
while :; do
  s=$(status) || s=""
  [ -n "$s" ] || { echo "CI の結果を取得できません。ネットワーク接続と gh の認証状態を確認してください。"; exit $UNREACHABLE; }
  set -- $s
  short=$(printf %.7s "$SHA")
  case "$1" in
    none) code=$NOT_STARTED; msg="$short の CI はまだない" ;;
    completed)
      case "$2" in
        success) code=$SUCCESS ;;
        failure) code=$FAILURE ;;
        *) code=$OTHER ;;
      esac
      msg="$short の CI 結果 ($2): $3"
      if [ "$code" = $FAILURE ] && [ "$WAIT" = 1 ] && python3 -B Tools/release/ci_runs.py waiting "${4:-}" 2>/dev/null; then
        code=$RUNNING; msg="$short の CI はランナー不足で取り消され、流し直しを待っている: $3"
      fi ;;
    *) code=$RUNNING; msg="$short の CI は走っている ($1): $3" ;;
  esac
  elapsed=$(( $(date +%s) - start ))
  if [ "$WAIT" = 0 ] || { [ "$code" != $RUNNING ] && [ "$code" != $NOT_STARTED ]; } \
     || { [ "$code" = $NOT_STARTED ] && [ "$elapsed" -gt $START_WAIT ]; } || [ "$elapsed" -gt $MAX_WAIT ]; then
    echo "$msg"; exit "$code"
  fi
  sleep 20
done
