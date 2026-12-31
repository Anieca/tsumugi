#!/bin/sh
set -eu
cd "$(dirname "$0")/../.."
ROOT=$(pwd)
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT

fail() { echo "$*"; exit 1; }

run() {
  rm -f "$WORK/calls"
  result=0
  USER=tester HOME="$WORK/home" TMPDIR="$WORK/tmp" CALLS="$WORK/calls" sh -c '
    sh() { echo "precheck $*" >> "$CALLS"; [ "$*" = scripts/daily-precheck.sh ] && return "$PRE"; return 0; }
    security() { [ -n "${TOKEN:-}" ] && echo "$TOKEN" || return 44; }
    claude() { printf "claude token=%s task=%s\n" "${CLAUDE_CODE_OAUTH_TOKEN:-}" "$2" >> "$CALLS"; return "$CLAUDE_STATUS"; }
    . scripts/daily.sh
  ' scripts/daily.sh || result=$?
  touch "$WORK/calls"
}

mkdir -p "$WORK/home" "$WORK/tmp"
export PRE CLAUDE_STATUS=0 TOKEN=

PRE=0; run
[ "$result" = 0 ] || fail "事前チェック 0: 終了コード $result"
grep -qx "claude token= task=$(head -1 Tools/daily/prompt.md)" "$WORK/calls" || fail "事前チェック 0 で prompt.md を渡さない: $(cat "$WORK/calls")"
grep -qx "precheck scripts/daily-precheck.sh --done" "$WORK/calls" || fail "事前チェック 0 で完了を記録しない"
[ ! -d "$WORK/tmp/tsumugi-daily.lock" ] || fail "終わったあとにロックが残る"
ls "$WORK/home/Library/Logs/tsumugi-daily/"*.log > /dev/null || fail "ログを書かない"

PRE=4; run
grep -q "^claude token= task=main の CI 失敗を修正し" "$WORK/calls" || fail "事前チェック 4 で CI の修正を渡さない: $(cat "$WORK/calls")"
! grep -q -- "--done" "$WORK/calls" || fail "事前チェック 4 で完了を記録する"

for PRE in 2 3 5; do
  run
  [ "$result" = 0 ] || fail "事前チェック $PRE: 終了コード $result"
  ! grep -q "^claude" "$WORK/calls" || fail "事前チェック $PRE で claude を呼ぶ"
done

PRE=0 CLAUDE_STATUS=1; run
! grep -q -- "--done" "$WORK/calls" || fail "claude が失敗しても完了を記録する"
grep -q "ログインが切れているなら" "$WORK/home/Library/Logs/tsumugi-daily/"*.log || fail "claude の失敗を書かない"
CLAUDE_STATUS=0

TOKEN=secret-token; run
grep -q "^claude token=secret-token " "$WORK/calls" || fail "キーチェーンのトークンを使わない: $(cat "$WORK/calls")"
TOKEN=

mkdir "$WORK/tmp/tsumugi-daily.lock"; run
[ "$result" = 0 ] || fail "ロック中: 終了コード $result"
! grep -q . "$WORK/calls" || fail "ロック中に事前チェックへ進む"
[ -d "$WORK/tmp/tsumugi-daily.lock" ] || fail "ほかの実行のロックを消す"
rmdir "$WORK/tmp/tsumugi-daily.lock"

sh scripts/daily.sh --help | grep -q "tsumugi-daily-claude" || fail "--help にトークンの置き方がない"
code=0; sh scripts/daily.sh --bogus > /dev/null || code=$?
[ "$code" = 2 ] || fail "知らない引数: 終了コード $code"
echo "daily: ok"
