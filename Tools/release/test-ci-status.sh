#!/bin/sh
set -eu
cd "$(dirname "$0")/../.."
STATE=$(mktemp -d)
trap 'rm -rf "$STATE"' EXIT

check() {
  expected=$1; shift
  echo 0 > "$STATE/calls"
  result=0
  out=$(sh -c '
    git() {
      case "$1" in
        rev-parse) echo 1234567890 ;;
        remote) echo https://github.com/example/tsumugi.git ;;
      esac
    }
    gh() {
      [ "$RUNS" != offline ] || return 1
      n=$(($(cat "$STATE/calls") + 1)); echo $n > "$STATE/calls"
      set -- $RUNS; [ "$n" -le $# ] || n=$#
      eval "run=\${$n}"
      case "$run" in
        none) echo none ;;
        *) echo "${run%%:*} ${run#*:} https://example.org 1" ;;
      esac
    }
    python3() { [ "$SHORTAGE" = 1 ]; }
    date() { echo $(( $(cat "$STATE/calls") * 100 )); }
    sleep() { :; }
    . scripts/ci-status.sh
  ' scripts/ci-status.sh "$@") || result=$?
  [ "$result" = "$expected" ] || { echo "RUNS=$RUNS SHORTAGE=$SHORTAGE $*: 終了コード $expected のはずが $result ($out)"; exit 1; }
}

export STATE RUNS SHORTAGE=0
RUNS=completed:success; check 0
RUNS=completed:failure; check 1
RUNS=in_progress:-; check 2
RUNS=none; check 3
RUNS=offline; check 4
RUNS=completed:cancelled; check 5
RUNS="in_progress:- completed:success"; check 0 --wait
RUNS="none none completed:failure"; check 1 --wait
RUNS="none"; check 3 --wait
[ "$(cat "$STATE/calls")" -le 4 ] || { echo "始まらない CI を 5 分より長く待った"; exit 1; }
RUNS="in_progress:-"; check 2 --wait
SHORTAGE=1
RUNS=completed:failure; check 1
RUNS="completed:failure completed:success"; check 0 --wait HEAD
echo "test-ci-status: 通った"
