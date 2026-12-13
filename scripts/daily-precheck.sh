#!/bin/sh
set -u
REPO=$(cd "$(dirname "$0")/.." && pwd)
export PATH="/opt/homebrew/bin:$HOME/.local/bin:$HOME/.elan/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"
cd "$REPO"
if [ "${1:-}" = "--done" ]; then
  exec python3 -B Tools/eval/daily.py finish
fi
[ "$(git branch --show-current)" = main ] || { echo "main ブランチ以外では日次処理を実行しません"; exit 3; }
git fetch -q --tags origin || exit 3
[ -z "$(git status --porcelain --untracked-files=no)" ] || { echo "未コミットの変更があるため、日次処理を中止します"; exit 3; }
git merge --ff-only -q origin/main || { echo "origin/main を取り込めないため、日次処理を中止します"; exit 3; }
ci=0
sh scripts/ci-status.sh --wait || ci=$?
case "$ci" in
  0) ;;
  1) exit 4 ;;
  *) echo "CI の成功を確認できないため、日次処理を中止します"; exit 3 ;;
esac
TAG=$(git describe --tags --abbrev=0) || exit 3
if [ -n "$(git log --oneline "$TAG"..HEAD -- Sources Tests spec Tools scripts Makefile Package.swift)" ]; then
  echo "$TAG のあとに、まだ出していない変更があるので何もしない"; exit 3
fi

swift build -c release --product tsumugi-cli > /dev/null || exit 3
.build/release/tsumugi-cli insights > /dev/null || exit 3
python3 -B Tools/eval/daily.py start || exit 3
