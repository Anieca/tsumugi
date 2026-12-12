#!/bin/sh
# Claude Code の Stop フック。コード・テスト・仕様を変えたのに release-check が通っていないうちは、ターンを終えさせない。
# 無限に止め続けないよう、フックで一度止めたあとの終了 (stop_hook_active) は通す。
input=$(cat)
case "$input" in *'"stop_hook_active":true'*|*'"stop_hook_active": true'*) exit 0 ;; esac
cd "${CLAUDE_PROJECT_DIR:-$(dirname "$0")/..}" || exit 0
[ -z "$(git status --porcelain -- Sources Tests spec Tools scripts Makefile Package.swift 2>/dev/null)" ] && exit 0
[ "$(cat build/release-check/passed 2>/dev/null)" = "$(sh scripts/tree-hash.sh)" ] && exit 0
cat <<'JSON'
{"decision": "block", "reason": "コード・テスト・仕様を変えたが、いまの中身で make release-check が通っていない。make release-check を実行し、落ちたら直して通すこと。通ったら CLAUDE.md の手順でリリースまで進める。人の判断が要る (CLAUDE.md の「人に戻すもの」に当たる) ときだけ、理由を書いて止まってよい。"}
JSON
