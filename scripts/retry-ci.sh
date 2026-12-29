#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
[ $# = 1 ] || { echo "使い方: sh scripts/retry-ci.sh <CI の run id>  (Retry ワークフローが呼ぶ)"
  echo "  ランナー不足で取り消されたジョブを流し直し、最後の試行が緑なら GITHUB_OUTPUT に green=true を書く"; exit 2; }
RUN=$1
REPO=${GITHUB_REPOSITORY:-$(git remote get-url origin | sed -E 's#^(https://github.com/|git@github.com:)##; s#\.git$##')}
field() { gh api "repos/$REPO/actions/runs/$RUN" --jq "$1"; }
while python3 -B Tools/release/ci_runs.py retryable "$RUN"; do
  before=$(field .run_attempt)
  echo "試行 $before はランナー不足で取り消された。取り消されたジョブを流し直す"
  gh api -X POST "repos/$REPO/actions/runs/$RUN/rerun-failed-jobs" > /dev/null
  until [ "$(field .run_attempt)" -gt "$before" ]; do sleep 15; done
  until [ "$(field .status)" = completed ]; do sleep 30; done
done
conclusion=$(field .conclusion)
echo "CI の結果: $conclusion (試行 $(field .run_attempt))"
[ "$conclusion" = success ] && green=true || green=false
echo "green=$green" >> "${GITHUB_OUTPUT:-/dev/null}"
