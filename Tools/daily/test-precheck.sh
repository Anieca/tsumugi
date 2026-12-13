#!/bin/sh
set -eu
cd "$(dirname "$0")/../.."

check() {
  result=0
  sh -c '
    git() {
      case "$1" in
        rev-parse) echo 1234567 ;;
        branch) echo main ;;
        describe) echo v0.0.0 ;;
      esac
    }
    gh() { [ "$CI_RESULT" != offline ] || return 1; echo "completed $CI_RESULT https://example.org" ; }
    swift() { exit 42; }  # CI 成功時だけビルドに到達する
    sh() { (script=$1; shift; . "$script"); }
    . scripts/daily-precheck.sh
  ' scripts/daily-precheck.sh || result=$?
  [ "$result" = "$1" ] || { echo "$CI_RESULT: expected $1, got $result"; exit 1; }
}

export CI_RESULT
CI_RESULT=success; check 42
CI_RESULT=failure; check 4
CI_RESULT=cancelled; check 3
CI_RESULT=offline; check 3
