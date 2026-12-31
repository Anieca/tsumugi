#!/bin/sh
set -u
READY=0
STOPPED=3
CI_FAILED=4
usage() {
  echo "使い方: sh scripts/daily-precheck.sh [--done]"
  echo "  引数なし: 日次処理を始めてよいかを確かめ、終了コードで返す"
  echo "    $READY: 始めてよい (Tools/daily/prompt.md を実行する)"
  echo "    $CI_FAILED: main の CI が失敗している (先に直して patch 版を出す)"
  echo "    $STOPPED: 始めない (main 以外、未コミットの変更、取り込めない、CI を確かめられない、未公開の変更がある、集計できない)"
  echo "  --done: 日次処理の完了を記録する"
}
case "${1:-}" in
  "") ;;
  --done) ;;
  --help|-h) usage; exit 0 ;;
  *) usage; exit 2 ;;
esac
REPO=$(cd "$(dirname "$0")/.." && pwd)
export PATH="/opt/homebrew/bin:$HOME/.local/bin:$HOME/.elan/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"
cd "$REPO"
if [ "${1:-}" = "--done" ]; then
  python3 -B Tools/eval/daily.py finish; exit
fi
[ "$(git branch --show-current)" = main ] || { echo "main ブランチ以外では日次処理を実行しません"; exit $STOPPED; }
git fetch -q --tags origin || exit $STOPPED
[ -z "$(git status --porcelain --untracked-files=no)" ] || { echo "未コミットの変更があるため、日次処理を中止します"; exit $STOPPED; }
git merge --ff-only -q origin/main || { echo "origin/main を取り込めないため、日次処理を中止します"; exit $STOPPED; }
ci=0
sh scripts/ci-status.sh --wait || ci=$?
case "$ci" in
  0) ;;
  1) exit $CI_FAILED ;;
  *) echo "CI の成功を確認できないため、日次処理を中止します"; exit $STOPPED ;;
esac
TAG=$(git describe --tags --abbrev=0) || exit $STOPPED
if [ -n "$(git log --oneline "$TAG"..HEAD -- $(sh scripts/tree-hash.sh --paths))" ]; then
  echo "$TAG のあとに、まだ出していない変更があるので何もしない"; exit $STOPPED
fi

swift build -c release --product tsumugi-cli > /dev/null || exit $STOPPED
.build/release/tsumugi-cli insights > /dev/null || exit $STOPPED
python3 -B Tools/eval/daily.py start || exit $STOPPED
