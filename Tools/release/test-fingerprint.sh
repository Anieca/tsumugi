#!/bin/sh
set -eu
cd "$(dirname "$0")/../.."
STATE=$(mktemp -d)
trap 'rm -rf "$STATE"' EXIT
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1
export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@example.org GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@example.org
fail() { echo "test-fingerprint: $*"; exit 1; }

W="$STATE/work"
git init -q "$W"
mkdir -p "$W/scripts" "$W/Sources" "$W/docs" "$W/Resources" "$W/build/release-check"
cp scripts/tree-hash.sh scripts/stop-check.sh scripts/rollback.sh "$W/scripts/"
echo 'let a = 1' > "$W/Sources/A.swift"
echo '# 変更履歴' > "$W/CHANGELOG.md"
echo '<p>v1</p>' > "$W/docs/releases.html"
echo '<string>0.1.0</string>' > "$W/Resources/Info.plist"
printf 'build/\n*.tmp\n' > "$W/.gitignore"
fp() { sh "$W/scripts/tree-hash.sh"; }
expect_same() { [ "$(fp)" = "$1" ] || fail "$2: 指紋が変わった"; }
expect_changed() { [ "$(fp)" != "$1" ] || fail "$2: 指紋が変わらない"; }

# --- tree-hash.sh ---
[ "$(sh "$W/scripts/tree-hash.sh" --paths)" = "Sources Tests spec Tools scripts Makefile Package.swift" ] || fail "--paths の一覧"
code=0; sh "$W/scripts/tree-hash.sh" --nope > /dev/null || code=$?
[ "$code" = 2 ] || fail "知らない引数で終了コード 2 のはずが $code"
before=$(fp)
git -C "$W" add -A && git -C "$W" commit -q -m init
expect_same "$before" "コミット"
echo '# 変更履歴 v0.2.0' > "$W/CHANGELOG.md"
echo '<p>v2</p>' > "$W/docs/releases.html"
echo '<string>0.2.0</string>' > "$W/Resources/Info.plist"
expect_same "$before" "CHANGELOG・docs・Info.plist の書き換え"
echo 'x' > "$W/Sources/scratch.tmp"
expect_same "$before" "無視するファイル"
echo 'let b = 2' > "$W/Sources/B.swift"
expect_changed "$before" "まだ追跡していないソース"
rm "$W/Sources/B.swift"
expect_same "$before" "追加したソースを消す"
echo 'let a = 2' > "$W/Sources/A.swift"
expect_changed "$before" "ソースの書き換え"
git -C "$W" checkout -q -- Sources/A.swift

# --- stop-check.sh ---
stop() {  # stop <Stop フックの入力> → 止めるなら block を出す
  printf '%s' "$1" | CLAUDE_PROJECT_DIR="$W" sh "$W/scripts/stop-check.sh"
}
blocks() { stop "$1" | grep -q '"decision": "block"'; }
passes() { [ -z "$(stop "$1")" ]; }
passes '{}' || fail "振る舞いに効くファイルに変更がなければ止めない"
echo 'let a = 3' > "$W/Sources/A.swift"
blocks '{}' || fail "release-check を通していない変更では止める"
passes '{"stop_hook_active": true}' || fail "一度止めたあとの終了は通す"
passes '{"stop_hook_active":true}' || fail "一度止めたあとの終了は通す (空白なし)"
fp > "$W/build/release-check/passed"
passes '{}' || fail "いまの中身で release-check が通っていれば止めない"
echo 'let a = 4' > "$W/Sources/A.swift"
blocks '{}' || fail "release-check のあとにまた変えたら止める"

# --- rollback.sh ---
for arg in "" --help; do
  code=0; out=$(sh "$W/scripts/rollback.sh" $arg) || code=$?
  [ "$code" = 2 ] || fail "rollback.sh '$arg': 終了コード 2 のはずが $code"
  echo "$out" | grep -q "使い方" || fail "rollback.sh '$arg': 使い方を出さない"
done
code=0; sh "$W/scripts/rollback.sh" 9.9.9 > /dev/null || code=$?
[ "$code" = 1 ] || fail "ないタグで終了コード 1 のはずが $code"
echo "test-fingerprint: 通った"
