#!/bin/sh
# 版を出す: sh scripts/release.sh <版>   (例: sh scripts/release.sh 0.9.0)
#   前提: main にいる。make release-check がいまの中身で通っている。docs/releases.html にその版の記事を書いてある。
#   コードを push して CI が緑になるのを待つ → CHANGELOG の Unreleased を版の節にする → 版の番号を上げてコミット → push して
#   CI をもう一度待つ → タグ → GitHub Release → make install。CI が赤なら、タグも GitHub Release も作らずに止まる。
set -e
cd "$(dirname "$0")/.."
V="$1"
[ -n "$V" ] || { echo "使い方: sh scripts/release.sh <版>"; exit 2; }
[ "$(git branch --show-current)" = main ] || { echo "main で実行すること"; exit 1; }
git fetch -q origin
git merge-base --is-ancestor origin/main HEAD || { echo "origin/main が手元の main に含まれていない (先に取り込むこと)"; exit 1; }
[ "$(cat build/release-check/passed 2>/dev/null)" = "$(sh scripts/tree-hash.sh)" ] || { echo "いまの中身で make release-check が通っていない"; exit 1; }
# 版を切る前に残っていてよい変更は、CHANGELOG と docs だけ
other=$(git status --porcelain --untracked-files=no | grep -v -E '^.. (CHANGELOG.md|docs/)' || true)
[ -z "$other" ] || { echo "CHANGELOG・docs 以外の変更が残っている (先にコミットすること):"; echo "$other"; exit 1; }
git rev-parse -q --verify "refs/tags/v$V" >/dev/null && { echo "タグ v$V はもうある"; exit 1; }

# CI が緑でないコミットからは版を出さない。手元で通っても、CI の古いコンパイラや素の環境で落ちることがある
if [ -n "$(git log --oneline origin/main..HEAD)" ]; then git push -q origin HEAD:main; fi
sh scripts/ci-status.sh --wait HEAD || { echo "CI が緑でないので版を出さない。落ちたジョブのログを読んで直し、流し直す"; exit 1; }

python3 Tools/release/bump.py "$V"
git add CHANGELOG.md Resources/Info.plist docs
git commit -q -m "v$V

Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>"
git tag -a "v$V" -m "v$V"
mkdir -p build/release-check
python3 Tools/release/bump.py "$V" --notes > "build/release-check/notes-v$V.md"

git push -q origin main
sh scripts/ci-status.sh --wait HEAD || {
  echo "版の番号を上げたコミットで CI が緑にならなかった。タグ v$V は push していない (git tag -d v$V で消し、直してから次の版で出す)"; exit 1; }
git push -q origin "v$V"
gh release create "v$V" --title "v$V" --notes-file "build/release-check/notes-v$V.md"

make install
echo "v$V を出した: $(gh release view "v$V" --json url -q .url)"
