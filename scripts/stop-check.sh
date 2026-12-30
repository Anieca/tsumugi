#!/bin/sh
input=$(cat)
case "$input" in *'"stop_hook_active":true'*|*'"stop_hook_active": true'*) exit 0 ;; esac
cd "${CLAUDE_PROJECT_DIR:-$(dirname "$0")/..}" || exit 0
[ -z "$(git status --porcelain -- $(sh scripts/tree-hash.sh --paths) 2>/dev/null)" ] && exit 0
[ "$(cat build/release-check/passed 2>/dev/null)" = "$(sh scripts/tree-hash.sh)" ] && exit 0
cat <<'JSON'
{"decision": "block", "reason": "現在の変更に対する検証結果がありません。make release-check を実行し、失敗した場合は build/release-check/report.md を確認してください。"}
JSON
