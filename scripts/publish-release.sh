#!/bin/sh
# 版のコミットからタグと GitHub Release を作る: sh scripts/publish-release.sh <コミット>
#   GitHub Actions の Release ワークフロー (.github/workflows/release.yml) が、CI が緑になったコミットで呼ぶ。手では呼ばない。
#   件名が「v<版>」で Info.plist の版と同じコミットだけを版とみなす。タグがもうあれば何もしない。
set -eu
cd "$(dirname "$0")/.."
SHA=$(git rev-parse "$1")
REPO=${GITHUB_REPOSITORY:-$(git remote get-url origin | sed -E 's#^(https://github.com/|git@github.com:)##; s#\.git$##')}
SUBJECT=$(git log -1 --format=%s "$SHA")
V=$(git show "$SHA:Resources/Info.plist" | sed -n 's#.*<key>CFBundleShortVersionString</key><string>\([^<]*\)</string>.*#\1#p')
[ "$SUBJECT" = "v$V" ] || { echo "版のコミットではない ($SUBJECT) ので何もしない"; exit 0; }
git fetch -q --tags origin
if git rev-parse -q --verify "refs/tags/v$V" >/dev/null; then
  echo "タグ v$V はもうあるので作らない"
else
  git -c user.name="github-actions[bot]" -c user.email="41898282+github-actions[bot]@users.noreply.github.com" \
    tag -a "v$V" -m "v$V" "$SHA"
  git push -q origin "v$V"
fi
if gh api "repos/$REPO/releases/tags/v$V" > /dev/null 2>&1; then
  echo "GitHub Release v$V はもうあるので作らない"; exit 0
fi
[ "$(git rev-parse "v$V^{commit}")" = "$SHA" ] || { echo "タグ v$V は別のコミットを指している ($(git rev-parse --short "v$V^{commit}"))"; exit 1; }
mkdir -p build/release-check
python3 Tools/release/bump.py "$V" --notes > "build/release-check/notes-v$V.md"
url=$(gh api -X POST "repos/$REPO/releases" -f tag_name="v$V" -f name="v$V" -F body=@"build/release-check/notes-v$V.md" --jq .html_url)
echo "v$V を出した: $url"
