#!/bin/sh
# リリースしてよいかの検査。すべて通ったら build/release-check/passed に指紋を書く (Stop フックとリリースの手順が見る)。
#   テスト → Lean の証明と期待値 → コメントの数 → 公開の検査 → 打鍵シナリオ → 前の版との候補の比較 → 速さ
# 結果は build/release-check/report.md。
set -e
cd "$(dirname "$0")/.."
OUT=build/release-check
mkdir -p "$OUT"
rm -f "$OUT/passed"
echo "# release-check $(date '+%Y-%m-%d %H:%M')" > "$OUT/report.md"

step() { printf "\n== %s\n" "$1"; }

step "テスト"
swift test 2>&1 | tee "$OUT/test.log" | grep -E "error:|Executed [0-9]+ tests" | tail -3
grep -q "with 0 failures" "$OUT/test.log" && ! grep -q "error:" "$OUT/test.log" || { echo "- ✗ テストが落ちた ($OUT/test.log)" >> "$OUT/report.md"; exit 1; }
echo "- テスト: $(grep -E 'Executed [0-9]+ tests' "$OUT/test.log" | tail -1 | sed 's/^[[:space:]]*//')" >> "$OUT/report.md"

step "Lean の証明と期待値"
(cd spec && lake build > /dev/null && lake exe gen-vectors composer > vectors/composer.json && lake exe gen-vectors session > vectors/session.json)
git diff --exit-code --quiet spec/vectors || { echo "- ✗ Lean のモデルから書き出した期待値がコミットしたものと違う (spec/vectors)" >> "$OUT/report.md"; exit 1; }
echo "- Lean: 証明が通り、期待値はコミットしたものと同じ" >> "$OUT/report.md"

step "コメント"
python3 Tools/refactor/comments.py check | tee -a "$OUT/report.md" | tail -3
python3 Tools/refactor/comments.py check > /dev/null || { echo "  - ✗ コメントを足すかわりに、名前・型・テスト・Lean の性質にする。残してよいのは // 外部: (外の事情) と // 根拠: (値の出どころ) だけ" >> "$OUT/report.md"; exit 1; }

step "公開の検査 (入力ログとの一致)"
python3 Tools/insights/guard.py --diff "$(git describe --tags --abbrev=0)" | tee -a "$OUT/report.md"
python3 Tools/insights/guard.py --diff "$(git describe --tags --abbrev=0)" > /dev/null || exit 1

step "CLI のビルド"
swift build -c release --product tsumugi-cli 2>&1 | tail -1

step "打鍵シナリオ"
python3 Tools/release/check.py scenarios

step "前の版との比較"
python3 Tools/release/check.py compare

step "速さ"
python3 Tools/release/check.py speed

sh scripts/tree-hash.sh > "$OUT/passed"
echo "- 通った (指紋 $(cat "$OUT/passed"))" >> "$OUT/report.md"
printf "\nrelease-check: 通った (%s)\n" "$OUT/report.md"
