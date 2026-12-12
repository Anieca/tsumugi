#!/bin/sh
# 入力ログから見つけた改善点を issue にする: sh scripts/file-issue.sh <題> <本文のファイル>
# 公開の検査 (Tools/insights/guard.py) を通ったときだけ起票する。ラベル insights を付ける。
set -e
cd "$(dirname "$0")/.."
TITLE="$1"; BODY="$2"
[ -n "$TITLE" ] && [ -f "$BODY" ] || { echo "使い方: sh scripts/file-issue.sh <題> <本文のファイル>"; exit 2; }
printf '%s\n' "$TITLE" > build/insights/.title
python3 Tools/insights/guard.py build/insights/.title "$BODY"
gh label create insights --color 1f47b8 --description "入力ログの分析から見つけた改善点" 2>/dev/null || true
gh issue create --title "$TITLE" --body-file "$BODY" --label insights
