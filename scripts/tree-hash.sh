#!/bin/sh
# 振る舞いに効くファイル (コード・テスト・仕様・検査) のいまの中身の指紋。release-check が通ったときの指紋と比べる。
# 中身だけから作るので、コミットしても変わらない。文書 (CHANGELOG・docs) と版の番号 (Info.plist) は含めない:
# リリースの手順で書き換えるため。
cd "$(dirname "$0")/.."
git ls-files -c -o --exclude-standard -z -- Sources Tests spec Tools scripts Makefile Package.swift \
  | sort -z | xargs -0 shasum 2>/dev/null | shasum | cut -d' ' -f1
