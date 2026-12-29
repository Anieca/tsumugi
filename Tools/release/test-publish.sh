#!/bin/sh
set -eu
cd "$(dirname "$0")/../.."
ROOT=$(pwd)
STATE=$(mktemp -d)
trap 'rm -rf "$STATE"' EXIT
export STATE GITHUB_REPOSITORY=example/tsumugi GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1
export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@example.org GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@example.org
fail() { echo "test-publish: $*"; exit 1; }

# --- publish-release.sh ---
git init -q --bare "$STATE/origin.git"
W="$STATE/work"
git init -q "$W"
git -C "$W" remote add origin "$STATE/origin.git"
mkdir -p "$W/scripts" "$W/Resources"
cp scripts/publish-release.sh "$W/scripts/"
commit() {  # commit <件名> <Info.plist の版>
  printf '<key>CFBundleShortVersionString</key><string>%s</string>\n' "$2" > "$W/Resources/Info.plist"
  git -C "$W" add -A && git -C "$W" commit -q --allow-empty -m "$1" && git -C "$W" rev-parse HEAD
}
publish() {  # publish <期待する終了コード> <コミット>
  : > "$STATE/gh.log"
  result=0
  out=$(sh -c '
    gh() {
      echo "$*" >> "$STATE/gh.log"
      case "$*" in
        *"-X POST"*) v=$(echo "$*" | sed -n "s/.*tag_name=\(v[^ ]*\).*/\1/p"); touch "$STATE/release-$v"; echo "https://example.org/$v" ;;
        *releases/tags/*) [ -f "$STATE/release-${2##*/}" ] ;;
      esac
    }
    python3() { echo "notes"; }
    . "$0"
  ' "$W/scripts/publish-release.sh" "$2" 2>&1) || result=$?
  [ "$result" = "$1" ] || fail "publish $2: 終了コード $1 のはずが $result ($out)"
}
created() { grep -q -- "-X POST" "$STATE/gh.log"; }
on_origin() { git -C "$STATE/origin.git" rev-parse -q --verify "refs/tags/$1^{commit}"; }

V1=$(commit v1.0.0 1.0.0)
OTHER=$(commit "版ではない変更" 1.0.0)
MISMATCH=$(commit v1.0.1 1.0.0)
git -C "$W" push -q origin HEAD:main

publish 0 "$OTHER";    ! created && ! on_origin v1.0.0 >/dev/null || fail "版でないコミットからタグか Release を作った"
publish 0 "$MISMATCH"; ! created && ! on_origin v1.0.1 >/dev/null || fail "件名と Info.plist の版が違うコミットからタグか Release を作った"
publish 0 "$V1";       created && [ "$(on_origin v1.0.0)" = "$V1" ] || fail "版のコミットからタグと Release を作らなかった"
[ -s "$W/build/release-check/notes-v1.0.0.md" ] || fail "リリースノートを書き出さなかった"
publish 0 "$V1";       ! created || fail "Release があるのにもう一度作った"

V2=$(commit v1.1.0 1.1.0)
git -C "$W" tag v1.1.0 "$OTHER" && git -C "$W" push -q origin v1.1.0
git -C "$W" tag -d v1.1.0 >/dev/null
publish 1 "$V2";       ! created || fail "タグが別のコミットを指すのに Release を作った"

# --- retry-ci.sh ---
retry() {  # retry <ランナー不足で取り消される回数> <最後の結果> <期待する green>
  echo 1 > "$STATE/attempt"; echo "$1" > "$STATE/shortages"; : > "$STATE/out"
  sh -c '
    gh() {
      case "$*" in
        *"-X POST"*) echo $(($(cat "$STATE/attempt") + 1)) > "$STATE/attempt"
                     echo $(($(cat "$STATE/shortages") - 1)) > "$STATE/shortages" ;;
        *.run_attempt) cat "$STATE/attempt" ;;
        *.status) echo completed ;;
        *.conclusion) [ "$(cat "$STATE/shortages")" -gt 0 ] && echo failure || echo "$CONCLUSION" ;;
      esac
    }
    python3() { [ "$(cat "$STATE/shortages")" -gt 0 ]; }
    sleep() { :; }
    . "$0"
  ' "$ROOT/scripts/retry-ci.sh" 42 > /dev/null
  [ "$(cat "$STATE/out")" = "green=$3" ] || fail "retry $1 $2: green=$3 のはずが $(cat "$STATE/out")"
  [ "$(cat "$STATE/attempt")" = $(($1 + 1)) ] || fail "retry $1 $2: 流し直しが $1 回のはずが $(($(cat "$STATE/attempt") - 1)) 回"
}
export GITHUB_OUTPUT="$STATE/out"
CONCLUSION=failure retry 0 failure false
CONCLUSION=success retry 0 success true
CONCLUSION=success retry 2 success true
CONCLUSION=failure retry 1 failure false
echo "test-publish: 通った"
