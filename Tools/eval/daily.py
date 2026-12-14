"""日次処理では、日付を除いた集計が変わったときだけ変更前の成績を保存する。"""
import hashlib
import json
import re
import sys

import quality

INSIGHTS = quality.ROOT / "build/insights"
ACTIVE = quality.OUT / "active"
LAST = INSIGHTS / "last-summary"


def signature(summary):
    eligible = sorted((r["category"], r["count"]) for r in summary["categories"]
                      if r["miss"] and r["count"] >= 3)
    return hashlib.sha256(json.dumps(eligible).encode()).hexdigest() if eligible else None


def review(rates):
    versions = sorted((v for v in rates if re.fullmatch(r"\d+\.\d+\.\d+", v)),
                      key=lambda s: tuple(map(int, s.split("."))))
    observations = []
    for v in versions[-2:]:
        n = rates[v]["commits"]
        k = rates[v].get("retyped", 0)
        observations.append((k, n))
        print(f"v{v} 打ち直し {k}/{n} ({k/n:.1%})")
    if len(observations) < 2 or any(n < 100 for _, n in observations):
        print("打ち直し率の比較は保留（2 バージョンで各 100 確定以上が必要）")
        return False
    (a, n), (b, m) = observations
    return 20 * (b*n - a*m) >= n*m


def start(summary):
    if review(summary.get("retyping", {})):
        sys.exit("打ち直し率が 5 ポイント以上上昇しました。日次公開を保留し、直近の変更を調査してください。")
    key = signature(summary)
    if not key or (LAST.exists() and LAST.read_text().strip() == key):
        sys.exit("新しい改善候補はありません")
    quality.main("baseline")
    ACTIVE.write_text(key)


def finish():
    if not ACTIVE.exists():
        sys.exit("日次処理の開始記録がありません")
    LAST.write_text(ACTIVE.read_text())
    ACTIVE.unlink()


if __name__ == "__main__":
    if sys.argv[1:] == ["start"]:
        import observations
        try:
            observations.report(observations.read(observations.ROOT))
        except (OSError, ValueError, TypeError, AttributeError):
            print("操作集計を読み込めませんでした。入力記録の分析を続けます。")
        start(json.loads((INSIGHTS / "summary.json").read_text()))
    elif sys.argv[1:] == ["finish"]:
        finish()
    else:
        sys.exit("usage: daily.py start|finish")
