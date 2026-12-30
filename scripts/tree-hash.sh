#!/bin/sh
cd "$(dirname "$0")/.."
BEHAVIOR_PATHS="Sources Tests spec Tools scripts Makefile Package.swift"
case "${1:-}" in
  "") ;;
  --paths) echo "$BEHAVIOR_PATHS"; exit 0 ;;
  *) echo "使い方: sh scripts/tree-hash.sh [--paths]"
     echo "  引数なし: 振る舞いに効くファイル ($BEHAVIOR_PATHS) のいまの中身の指紋を出す。"
     echo "    release-check が通ったときの指紋と比べる。コミットしても変わらない。"
     echo "    CHANGELOG・docs・Info.plist は版を出す手順で書き換えるので含めない"
     echo "  --paths: 指紋に含める場所を出す (Stop フックと日次の事前チェックが使う)"; exit 2 ;;
esac
git ls-files -c -o --exclude-standard -z -- $BEHAVIOR_PATHS \
  | sort -z | xargs -0 shasum 2>/dev/null | shasum | cut -d' ' -f1
