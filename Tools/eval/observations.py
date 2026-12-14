"""端末内の操作集計だけを読む。"""
import argparse
from collections import Counter, defaultdict
import json
from pathlib import Path

ROOT = Path.home() / "Library/Application Support/Tsumugi/writing"
ENDS = "tab typed different escape continued replaced left expired".split()


def validate(c):
    for name in ("ghost", "fix"):
        if c[name + ".shown"] != sum(c[name + "." + end] for end in ENDS):
            raise ValueError(name + " の表示数と終了数が一致しません")
    if c["zenz.requests"] != sum(c["zenz." + k] for k in ("onTime", "late", "discarded", "empty", "protected")):
        raise ValueError("zenz の依頼数と結果数が一致しません")
    if c["commit"] != c["first"] + c["other"] + c["completion"]:
        raise ValueError("確定数と内訳が一致しません")


def read(root, detail=False, day=None):
    rows = defaultdict(Counter)
    for path in sorted(root.glob("metrics-*.json")):
        date, version = path.stem[8:18], path.stem[19:]
        if day and date != day:
            continue
        for app, groups in json.loads(path.read_text()).items():
            for group, counts in groups.items():
                c = Counter(counts)
                validate(c)
                rows[version, app, group if detail else "全体"].update(c)
    return rows


def p95(c, prefix):
    bins = [(key[len(prefix):], n) for key, n in c.items() if key.startswith(prefix)]
    total = sum(n for _, n in bins)
    acc = 0
    for limit, n in sorted(bins, key=lambda b: int(b[0]) if b[0] != "more" else float("inf")):
        acc += n
        if acc * 20 >= 19 * total:
            return ">3000ms" if limit == "more" else "≤" + limit + "ms"
    return "—"


def report(rows):
    for (version, app, group), c in sorted(rows.items()):
        def rate(key, base):
            k, n = c[key], c[base]
            return f"{k}/{n} ({k/n:.1%})" if n else "—"

        print(f"v{version} {app} {group}")
        print(f"  確定 {c['commit']} 別候補 {rate('other', 'commit')} 候補を見て戻る {c['returned']} "
              f"選択操作 {c['choice']} 文節伸縮 {c['resize']} 英字指定 {c['latin']} 直後の削除 {c['deleteAfter']} "
              f"取り消し {c['undoAfter']} 未確定の取消 {c['cancel']} 打鍵p95 {p95(c, 'key.')}")
        for key, title in [('ghost', '先読み'), ('fix', '修正')]:
            print(f"  {title} Tab {rate(key+'.tab', key+'.shown')} 同じ読み {c[key+'.typed']} "
                  f"異なる読み {c[key+'.different']} 継続 {c[key+'.continued']} Esc {c[key+'.escape']} "
                  f"差し替え {c[key+'.replaced']} 離脱 {c[key+'.left']} 失効 {c[key+'.expired']} "
                  f"表示p95 {p95(c, key+'.ms.')}")
        print(f"  修正適用 成功 {c['apply.success']} 失敗 {c['apply.failure']} 未確認 {c['apply.unknown']}")
        print(f"  zenz 期限超過 {rate('zenz.timeout', 'zenz.requests')} 期限内反映 {c['zenz.onTime']} "
              f"遅延反映 {c['zenz.late']} 破棄 {c['zenz.discarded']} 候補なし {c['zenz.empty']} "
              f"学習保護 {c['zenz.protected']} 待機p95 {p95(c, 'wait.')} 実行p95 {p95(c, 'run.')}")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--detail", action="store_true")
    parser.add_argument("--day", metavar="YYYY-MM-DD")
    args = parser.parse_args()
    rows = read(ROOT, args.detail, args.day)
    if not rows:
        print("該当する操作集計はありません。")
    report(rows)
