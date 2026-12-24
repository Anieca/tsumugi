#!/bin/sh
# GitHub Actions の CI (.github/workflows/ci.yml) がそのコミットで通っているか: sh scripts/ci-status.sh [--wait] [<コミット>]
#   コミットを省くと origin/main の先頭。--wait を付けると、終わるまで待つ (始まっていなければ始まるのを 5 分まで待つ)。
#   --wait では、macOS のジョブがランナー不足で取り消されたときも、Retry ワークフローの流し直しが終わるまで待つ。
#   終了コード: 0 成功 / 1 失敗 / 2 実行中 / 3 未実行 / 4 取得失敗 / 5 キャンセルなど
# 作業の最初 (daily-precheck.sh) と、版を出すとき (release.sh) に使う。赤なら、ほかの作業より先にそれを直す (CLAUDE.md)。
set -u
cd "$(dirname "$0")/.."
WAIT=0
[ "${1:-}" = "--wait" ] && { WAIT=1; shift; }
if [ -n "${1:-}" ]; then
  SHA=$(git rev-parse "$1") || exit 4
else
  git fetch -q origin main || exit 4
  SHA=$(git rev-parse origin/main) || exit 4
fi
REPO=$(git remote get-url origin | sed -E 's#^(https://github.com/|git@github.com:)##; s#\.git$##')

status() {
  gh api "repos/$REPO/actions/workflows/ci.yml/runs?head_sha=$SHA&per_page=20" \
    --jq '.workflow_runs | sort_by(.created_at) | last | if . == null then "none" else "\(.status) \(.conclusion // "-") \(.html_url) \(.id)" end' 2>/dev/null
}

start=$(date +%s)
while :; do
  s=$(status) || s=""
  [ -n "$s" ] || { echo "CI の結果を取得できません。ネットワーク接続と gh の認証状態を確認してください。"; exit 4; }
  set -- $s
  short=$(printf %.7s "$SHA")
  case "$1" in
    none) code=3; msg="$short の CI はまだない" ;;
    completed)
      case "$2" in
        success) code=0 ;;
        failure) code=1 ;;
        *) code=5 ;;
      esac
      msg="$short の CI 結果 ($2): $3"
      if [ "$code" = 1 ] && [ "$WAIT" = 1 ] && python3 -B Tools/release/ci_runs.py waiting "${4:-}" 2>/dev/null; then
        code=2; msg="$short の CI はランナー不足で取り消され、流し直しを待っている: $3"
      fi ;;
    *) code=2; msg="$short の CI は走っている ($1): $3" ;;
  esac
  elapsed=$(( $(date +%s) - start ))
  if [ "$WAIT" = 0 ] || { [ "$code" != 2 ] && [ "$code" != 3 ]; } || { [ "$code" = 3 ] && [ "$elapsed" -gt 300 ]; } || [ "$elapsed" -gt 7200 ]; then
    echo "$msg"; exit "$code"
  fi
  sleep 20
done
