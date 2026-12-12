#!/bin/sh
# 毎日の自走の前提を確かめ、入力ログを分析する: sh scripts/daily-precheck.sh
# 終了コード 0 なら進めてよい。4 なら main の CI が赤なので、ほかより先にそれを直して版を出す。それ以外は理由を出して終える (何もしない日)。
# 最後まで回せた日は sh scripts/daily-precheck.sh --done で、その日の分析を済んだものとして記録する。
set -u
REPO=$(cd "$(dirname "$0")/.." && pwd)
export PATH="/opt/homebrew/bin:$HOME/.local/bin:$HOME/.elan/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"
cd "$REPO"
if [ "${1:-}" = "--done" ]; then
  shasum build/insights/summary.json | cut -d' ' -f1 > build/insights/last-summary
  echo "記録した"; exit 0
fi
[ "$(git branch --show-current)" = main ] || { echo "main にいないので何もしない"; exit 3; }
git fetch -q origin
[ -z "$(git status --porcelain --untracked-files=no)" ] || { echo "コミットしていない変更が残っている (前回の変更がまだ出ていない) ので何もしない"; exit 3; }
git merge --ff-only -q origin/main || { echo "origin/main を取り込めないので何もしない"; exit 3; }
sh scripts/ci-status.sh --wait || { echo "main の CI が緑でない。ほかより先に、落ちたジョブのログを読んで直し、patch 版を出す"; exit 4; }
TAG=$(git describe --tags --abbrev=0)
if [ -n "$(git log --oneline "$TAG"..HEAD -- Sources Tests spec Tools scripts Makefile Package.swift)" ]; then
  echo "$TAG のあとに、まだ出していない変更があるので何もしない"; exit 3
fi

swift build -c release --product tsumugi-cli > /dev/null
.build/release/tsumugi-cli insights > /dev/null
comments=$(python3 Tools/refactor/comments.py check | sed -n 's/.*合計 \([0-9]*\) .*/\1/p')
summary=$(shasum build/insights/summary.json | cut -d' ' -f1)
if [ "${comments:-0}" = 0 ] && [ "$summary" = "$(cat build/insights/last-summary 2>/dev/null)" ]; then
  echo "やることがない (コメントなし・前回から分析に変化なし) ので終える"; exit 3
fi

echo "進めてよい (コメント ${comments:-0} 個、分析 build/insights/summary.json)"
