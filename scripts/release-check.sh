#!/bin/sh
# リリースしてよいかの検査。すべて通ったら build/release-check/passed に指紋を書く (Stop フックとリリースの手順が見る)。
#   テスト → Lean の証明と期待値 → コメントの数 → 公開の検査 → CLI のビルド → 打鍵シナリオ → 前の版との候補の比較 → 速さ
# 結果は build/release-check/report.md。
#   sh scripts/release-check.sh                 すべて (リリースの前に、この Mac で)
#   sh scripts/release-check.sh --ci            CI (macOS) で回す分: 持ち主の Mac の入力ログと、前の版との比べ方の判断に頼らないもの
#   sh scripts/release-check.sh --only lean     名前を挙げた検査だけ (空白区切り、CI の Lean のジョブが使う)
# CI の検査はこのスクリプトを呼ぶだけにして、手元と CI で中身がずれないようにする。
set -e
cd "$(dirname "$0")/.."
ALL="test lean comments guard cli scenarios compare speed retype"
CI_STEPS="test comments cli scenarios"
case "${1:-}" in
  "") STEPS=$ALL ;;
  --ci) STEPS=$CI_STEPS ;;
  --only) shift; STEPS="$*" ;;
  *) echo "使い方: sh scripts/release-check.sh [--ci | --only <検査>...]  検査: $ALL"; exit 2 ;;
esac
for s in $STEPS; do
  case " $ALL " in *" $s "*) ;; *) echo "知らない検査: $s (検査: $ALL)"; exit 2 ;; esac
done
wants() { case " $STEPS " in *" $1 "*) return 0 ;; *) return 1 ;; esac; }

OUT=build/release-check
mkdir -p "$OUT"
rm -f "$OUT/passed"
echo "# release-check $(date '+%Y-%m-%d %H:%M') ($STEPS)" > "$OUT/report.md"

step() { printf "\n== %s\n" "$1"; }

if wants test; then
  step "テスト"
  python3 -B Tools/release/test_notes.py
  python3 -B Tools/release/test_ci_runs.py
  sh Tools/daily/test-precheck.sh > "$OUT/precheck.log" || { cat "$OUT/precheck.log"; exit 1; }
  swift test 2>&1 | tee "$OUT/test.log" | grep -E "error:|Executed [0-9]+ tests" | tail -3
  grep -q "with 0 failures" "$OUT/test.log" && ! grep -q "error:" "$OUT/test.log" || {
    echo "- ✗ テストが落ちた ($OUT/test.log)" >> "$OUT/report.md"; grep -E "error:" "$OUT/test.log" | sort -u | head -20; exit 1; }
  echo "- テスト: $(grep -E 'Executed [0-9]+ tests' "$OUT/test.log" | tail -1 | sed 's/^[[:space:]]*//')" >> "$OUT/report.md"
fi

if wants lean; then
  step "Lean の証明と期待値"
  (cd spec && lake build > /dev/null && lake exe gen-vectors composer > vectors/composer.json && lake exe gen-vectors session > vectors/session.json)
  git diff --exit-code --quiet spec/vectors || { echo "- ✗ Lean のモデルから書き出した期待値がコミットしたものと違う (spec/vectors)" >> "$OUT/report.md"; git diff --stat spec/vectors; exit 1; }
  echo "- Lean: 証明が通り、期待値はコミットしたものと同じ" >> "$OUT/report.md"
fi

if wants comments; then
  step "コメント"
  python3 Tools/refactor/comments.py check | tee -a "$OUT/report.md" | tail -3
  python3 Tools/refactor/comments.py check > /dev/null || { echo "  - ✗ コメントを足すかわりに、名前・型・テスト・Lean の性質にする。残してよいのは // 外部: (外の事情) と // 根拠: (値の出どころ) だけ" >> "$OUT/report.md"; exit 1; }
fi

if wants guard; then
  step "公開の検査 (入力ログとの一致)"
  python3 Tools/insights/guard.py --diff "$(git describe --tags --abbrev=0)" | tee -a "$OUT/report.md"
  python3 Tools/insights/guard.py --diff "$(git describe --tags --abbrev=0)" > /dev/null || exit 1
fi

if wants cli || wants scenarios || wants compare || wants speed || wants retype; then
  step "CLI のビルド"
  swift build -c release --product tsumugi-cli > "$OUT/cli.log" 2>&1 || {
    echo "- ✗ CLI のビルドが落ちた ($OUT/cli.log)" >> "$OUT/report.md"; tail -30 "$OUT/cli.log"; exit 1; }
  tail -1 "$OUT/cli.log"
fi

if wants scenarios; then
  step "打鍵シナリオ"
  python3 Tools/release/check.py scenarios
  python3 -B Tools/eval/test_quality.py
fi

if wants compare; then
  step "前の版との比較"
  python3 Tools/release/check.py compare
fi

if wants speed; then
  step "速さ"
  python3 Tools/release/check.py speed
fi

if wants retype; then
  step "技術文書の再入力と zenz の固定評価"
  python3 -B Tools/eval/retype.py --check > "$OUT/retype.log" || { cat "$OUT/retype.log"; exit 1; }
  tee -a "$OUT/report.md" < "$OUT/retype.log"
fi

if [ "$STEPS" = "$ALL" ]; then
  sh scripts/tree-hash.sh > "$OUT/passed"
  echo "- 通った (指紋 $(cat "$OUT/passed"))" >> "$OUT/report.md"
fi
printf "\nrelease-check: 通った (%s: %s)\n" "$STEPS" "$OUT/report.md"
