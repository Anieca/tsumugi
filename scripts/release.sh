#!/bin/sh
# 版を出す: sh scripts/release.sh <版> [--cloud]   (例: sh scripts/release.sh 0.9.7)
#   前提: main にいる。docs/releases.html にその版の記事を書いてある。この Mac では make release-check がいまの中身で通っている。
#   コードを push して CI が緑になるのを待つ → CHANGELOG の Unreleased を版の節にする → 版の番号を上げてコミット → push。
#   版のコミットで CI が緑になると、GitHub Actions の Release ワークフローがタグと GitHub Release を作る。それを待つ → make install。
#   CI が赤なら、タグも GitHub Release もできずに止まる。
#   --cloud: swift の動かないクラウドの作業セッションから出すとき。手元の release-check と make install を省き、CI の検査だけに頼る。
set -e
cd "$(dirname "$0")/.."
V="$1"
[ -n "$V" ] || { echo "使い方: sh scripts/release.sh <版> [--cloud]"; exit 2; }
CLOUD=0
[ "${2:-}" = "--cloud" ] && CLOUD=1
REPO=$(git remote get-url origin | sed -E 's#^(https://github.com/|git@github.com:)##; s#\.git$##')
[ "$(git branch --show-current)" = main ] || { echo "main で実行すること"; exit 1; }
git fetch -q --tags origin
git merge-base --is-ancestor origin/main HEAD || { echo "origin/main が手元の main に含まれていない (先に取り込むこと)"; exit 1; }
if [ "$CLOUD" = 0 ]; then
  [ "$(cat build/release-check/passed 2>/dev/null)" = "$(sh scripts/tree-hash.sh)" ] || { echo "いまの中身で make release-check が通っていない"; exit 1; }
fi
# 版を切る前に残っていてよい変更は、CHANGELOG と docs だけ
other=$(git status --porcelain --untracked-files=no | grep -v -E '^.. (CHANGELOG.md|docs/)' || true)
[ -z "$other" ] || { echo "CHANGELOG・docs 以外の変更が残っている (先にコミットすること):"; echo "$other"; exit 1; }
git rev-parse -q --verify "refs/tags/v$V" >/dev/null && { echo "タグ v$V はもうある"; exit 1; }
# CHANGELOG の各版にリリースノートの記事があるか。--cloud でも流れる (版のコミットを CI で落とさない)
python3 -B Tools/release/test_notes.py 2>&1 | tail -3
python3 -B Tools/release/test_notes.py >/dev/null 2>&1 || { echo "Tools/release/test_notes.py が通らない (CHANGELOG と docs/releases.html を直す)"; exit 1; }

if [ -f build/quality/active ]; then
  [ "$CLOUD" = 0 ] || { echo "日次処理では Mac での評価が必要です"; exit 1; }
  make quality-check
fi

# CI が緑でないコミットからは版を出さない。手元で通っても、CI の古いコンパイラや素の環境で落ちることがある
if [ -n "$(git log --oneline origin/main..HEAD)" ]; then git push -q origin HEAD:main; fi
sh scripts/ci-status.sh --wait HEAD || { echo "CI が緑でないので版を出さない。落ちたジョブのログを読んで直し、流し直す"; exit 1; }

python3 Tools/release/bump.py "$V"
git add CHANGELOG.md Resources/Info.plist docs
git commit -q -m "v$V

Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>"
mkdir -p build/release-check
python3 Tools/release/bump.py "$V" --notes > "build/release-check/notes-v$V.md"
git push -q origin HEAD:main

sh scripts/ci-status.sh --wait HEAD || {
  echo "版のコミットで CI が緑にならなかったので、v$V は出ていない。直してから次の版で出す"; exit 1; }
# Release ワークフローは CI が終わってから始まる
i=0
until url=$(gh api "repos/$REPO/releases/tags/v$V" --jq .html_url 2>/dev/null); do
  i=$((i + 1))
  [ "$i" -le 40 ] || { echo "CI は緑だが、10 分待っても GitHub Release v$V ができない (Actions の Release ワークフローを確かめる)"; exit 1; }
  sleep 15
done
git fetch -q --tags origin

[ "$CLOUD" = 1 ] || make install
echo "v$V を出した: $url"
