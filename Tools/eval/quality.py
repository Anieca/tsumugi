"""固定データで測定する。baseline は日次処理の開始時、check は変更後に実行する。"""
import csv
import hashlib
import json
import os
from pathlib import Path
import re
import subprocess
import sys

import longform

ROOT = Path(__file__).resolve().parents[2]
DATA = ROOT / "Tools/eval"
OUT = ROOT / "build/quality"
BASE = OUT / "baseline.json"
CLI = ROOT / ".build/release/tsumugi-cli"


def cases():
    with (DATA / "quality.tsv").open(encoding="utf-8") as f:
        rows = list(csv.DictReader(f, delimiter="\t"))
    if not rows or len({r["id"] for r in rows}) != len(rows) or len({r["keys"] for r in rows}) != len(rows):
        raise ValueError("評価例が空、または ID・打鍵列が重複しています")
    for row in rows:
        if (not row["id"] or not row["group"] or not re.fullmatch("[A-Za-z_]+", row["keys"])
                or not all(row["expected"].split("|")) or None in row):
            raise ValueError(row)
        for target in row["expected"].split("|"):
            if bool(latin(target)) != (row["group"] == "mixed"):
                raise ValueError(row["id"] + " の英字ラベルを確認してください")
    return rows


def latin(text):
    return re.findall("[A-Za-z_]+", text)


def score(rows, raw):
    outputs = raw.pop("outputs")
    if set(outputs) != {r["id"] for r in rows}:
        raise ValueError("評価対象と結果の ID が一致しません")
    hits, false_latin, missed_latin = [], [], []
    groups = {}
    for r in rows:
        key = r["id"]
        got = outputs[key]
        targets = r["expected"].split("|")
        hit = got in targets
        count = groups.setdefault(r["group"], [0, 0])
        count[0] += int(hit)
        count[1] += 1
        if hit:
            hits.append(key)
        if latin(targets[0]):
            if all(latin(got) != latin(t) for t in targets):
                missed_latin.append(key)
        elif latin(got):
            false_latin.append(key)
    return dict(raw, groups=groups, hits=hits, false_latin=false_latin, missed_latin=missed_latin)


def measure():
    rows = cases()
    digest = hashlib.sha256()
    for path in (DATA / "quality.tsv", DATA / "corpus-habit.tsv", ROOT / "build/system.dict",
                 DATA / "longform.py", ROOT / "Sources/tsumugi-cli/Longform.swift",
                 DATA / "quality.py", ROOT / "Sources/tsumugi-cli/Quality.swift",
                 ROOT / "Sources/tsumugi-cli/Eval.swift"):
        digest.update(hashlib.sha256(path.read_bytes()).digest())
    env = {k: v for k, v in os.environ.items() if not k.startswith(("TSUMUGI_", "MX_"))}
    payload = [{k: r[k] for k in ("id", "keys")} for r in rows]
    raw = subprocess.check_output([CLI, "quality"], cwd=ROOT, env=env, input=json.dumps(payload), text=True)
    return dict(score(rows, json.loads(raw)), dataset=digest.hexdigest(),
                commit=subprocess.check_output(["git", "rev-parse", "HEAD"], cwd=ROOT, text=True).strip())


def decide(before, after):
    if any(before[k] != after[k] for k in ("dataset", "base", "strokes")):
        return "invalid", ["評価条件が一致しません"]
    losses, gains = [], []
    for name in longform.DEV:
        a = before.get("longform", {}).get(name)
        b = after.get("longform", {}).get(name)
        if not a or not b or any(a[k] != b[k] for k in ("chars", "units", "input_keys")):
            return "invalid", [name + " の評価対象が一致しません"]
        for metric in ("manual", "unresolved", "space_only"):
            if b[metric] > a[metric]:
                losses.append(name + " " + metric)
        if b["manual"] < a["manual"]:
            gains.append(name + " manual")
    for key in ("hits", "false_latin", "missed_latin"):
        a, b = set(before[key]), set(after[key])
        if key != "hits":
            a, b = b, a
        if a - b:
            losses.append(key + " " + ", ".join(sorted(a - b)))
        if b - a:
            gains.append(key + " " + ", ".join(sorted(b - a)))
    for key in ("keys", "wrong", "misconverted"):
        if before[key] != after[key]:
            (gains if after[key] < before[key] else losses).append(key)
    if after["p95_ms"] > max(before["p95_ms"] * 1.25, before["p95_ms"] + 0.5):
        losses.append("p95_ms")
    if losses:
        return "reject", losses
    if any(k.endswith(" manual") for k in gains):
        return "accept", gains
    return "hold", ["改善を確認できません"]


def describe(result):
    total = sum(n for _, n in result["groups"].values())
    mixed = result["groups"]["mixed"][1]
    print(f"第一候補 {len(result['hits'])}/{total}  日本語の英字誤判定 {len(result['false_latin'])}/{total-mixed}"
          f"  英字の不一致 {len(result['missed_latin'])}/{mixed}")
    print("  ".join(f"{g} {n}/{d}" for g, (n, d) in result["groups"].items()))
    print(f"打鍵 {result['base']} → {result['keys']}（{1-result['keys']/result['base']:.1%} 削減）"
          f"  誤提案 {result['wrong']}/{result['shown']}  誤変換 {result['misconverted']} 件"
          f"  p95 {result['p95_ms']:.3f} ms（{result['strokes']} 打鍵）")


def main(mode):
    OUT.mkdir(parents=True, exist_ok=True)
    if mode == "baseline" and (OUT / "active").exists():
        sys.exit("日次評価の比較元は処理中に更新できません")
    result = measure()
    describe(result)
    if mode in ("baseline", "check"):
        result["longform"] = longform.run(longform.DEV)
    if mode == "check":
        before = json.loads(BASE.read_text())
        subprocess.run(["git", "merge-base", "--is-ancestor", before["commit"], "HEAD"], cwd=ROOT, check=True)
        result["decision"], result["reason"] = decide(before, result)
        print(result["decision"], *result["reason"])
    dest = BASE if mode == "baseline" else OUT / (mode + ".json")
    dest.write_text(json.dumps(result, ensure_ascii=False, indent=2) + "\n")
    if mode == "check" and result["decision"] != "accept":
        sys.exit(1)


if __name__ == "__main__":
    if sys.argv[1:] not in (["measure"], ["baseline"], ["check"]):
        sys.exit("usage: quality.py measure|baseline|check")
    main(sys.argv[1])
