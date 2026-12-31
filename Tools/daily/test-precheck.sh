#!/bin/sh
set -eu
cd "$(dirname "$0")/../.."

fail() { echo "$*"; exit 1; }

check() {
  expected=$1 label=$2; shift 2
  result=0
  out=$(sh -c '
    git() {
      case "$1" in
        rev-parse) echo 1234567 ;;
        branch) echo "${BRANCH:-main}" ;;
        describe) echo v0.0.0 ;;
        status) echo "${DIRTY:-}" ;;
        log) echo "${UNRELEASED:-}" ;;
      esac
    }
    gh() { [ "$CI_RESULT" != offline ] || return 1; echo "completed $CI_RESULT https://example.org" ; }
    swift() { exit 42; }
    python3() { case "$*" in *daily.py*) echo "python3 $*" ;; *) command python3 "$@" ;; esac; }
    sh() { (script=$1; shift; . "$script"); }
    . scripts/daily-precheck.sh
  ' scripts/daily-precheck.sh "$@" 2>&1) || result=$?
  [ "$result" = "$expected" ] || fail "$label: 終了コード $result (期待 $expected): $out"
}

export CI_RESULT=success BRANCH DIRTY UNRELEASED

check 42 "CI 成功ならビルドに進む"
CI_RESULT=failure; check 4 "CI 失敗"
CI_RESULT=cancelled; check 3 "CI 取り消し"
CI_RESULT=offline; check 3 "CI 取得失敗"
CI_RESULT=success

BRANCH=topic; check 3 "main 以外"
echo "$out" | grep -q "main ブランチ以外" || fail "main 以外の理由が出ない: $out"
BRANCH=main

DIRTY=" M Sources/a.swift"; check 3 "未コミットの変更"
echo "$out" | grep -q "未コミット" || fail "未コミットの理由が出ない: $out"
DIRTY=

UNRELEASED="abc1234 未公開"; check 3 "未公開の変更"
echo "$out" | grep -q "まだ出していない変更" || fail "未公開の理由が出ない: $out"
UNRELEASED=

check 0 "--done は完了を記録する" --done
echo "$out" | grep -q "daily.py finish" || fail "--done が daily.py finish を呼ばない: $out"

check 2 "知らない引数" --bogus

help=$(sh scripts/daily-precheck.sh --help)
for code in 0 3 4; do
  echo "$help" | grep -q "^    $code: " || fail "--help に終了コード $code がない"
  grep -q "^| $code |" CLAUDE.md || [ "$code" = 3 ] || fail "CLAUDE.md の表に終了コード $code がない"
done
echo "daily-precheck: ok"
