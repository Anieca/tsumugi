"""長文の再入力ベンチマーク。本文と実際の出力は build/longform 内だけに置く。"""
import argparse
from collections import Counter
import hashlib
import json
import os
from pathlib import Path
import subprocess

ROOT = Path(__file__).resolve().parents[2]
OUT = ROOT / "build/longform"
CLI = ROOT / ".build/release/tsumugi-cli"
DEV = ("melos", "spider", "mdn")
HOLDOUT = ("botchan",)
HASHES = {
    "melos": "020468d5102459e8f041559468ccfac7efb1e1fff821e2a7a2d97048f615db80",
    "spider": "e6c88a4c537793f1d0ac125f441dbd88aeda2466d4f508ab2ec55559cbf78426",
    "mdn": "89e3a9468bfb502a77a67cee32297ced060206b0f7cf3c0c2c67d08797c51aaf",
    "botchan": "621e2902dd411de1f36957ab7ff3d29b63842bffd5dd29057907af34e9ca7ca7",
}


def load(name):
    path = OUT / (name + ".json")
    if not path.is_file():
        raise SystemExit("長文データがありません。make longform-data を実行してください。")
    data = path.read_bytes()
    if hashlib.sha256(data).hexdigest() != HASHES[name]:
        raise SystemExit(f"{name} の内容が変化しました。原文と読みを確認し、基準を再作成してください。")
    return data


def replay(data, llm=False, learn=True):
    args = [CLI, "longform"]
    if llm:
        args.append("--llm")
    if not learn:
        args.append("--no-learn")
    env = {k: v for k, v in os.environ.items() if not k.startswith(("TSUMUGI_", "MX_"))}
    return json.loads(subprocess.check_output(args, input=data, cwd=ROOT, env=env))


def summarize(rows, attempts):
    if len(rows) != len(attempts):
        raise ValueError("入力と出力の件数が一致しません")
    values = Counter()
    for row, attempt in zip(rows, attempts):
        status = attempt["status"]
        target = row["target"]
        if status not in ("auto", "selected", "unresolved"):
            values["skipped"] += 1
            values["skip_" + status] += 1
            continue
        values["chars"] += len(target.replace(" ", ""))
        values["units"] += 1
        values[status] += 1
        values["manual"] += int(status != "auto")
        values["input_keys"] += attempt["keys"]
        values["choice_keys"] += attempt["choices"]
        values["move_keys"] += attempt["moves"]
        values["resize_keys"] += attempt["resizes"]
        values["resize_units"] += int(attempt["resizes"] > 0)
        first = attempt["first"]
        if first.replace(" ", "") == target.replace(" ", ""):
            values["space_only"] += int(first != target)
            values["spaces_checked"] += target.count(" ")
        elif " " in target:
            values["mixed_mismatch"] += 1
    if not values["chars"]:
        raise ValueError("採点可能な文字がありません")
    for key in ("auto", "selected", "unresolved", "skipped"):
        values[key] += 0
    values["key_floor"] = (values["input_keys"] + values["units"] + values["manual"] +
                           values["move_keys"] + values["choice_keys"] + values["resize_keys"])
    return dict(values)


def describe(name, r):
    print(f"{name}: {r['chars']} 字、手動 {r['manual']}/{r['units']} 区間"
          f"（{1000*r['manual']/r['chars']:.1f} 回/千字）、無修正 {r['auto']/r['units']:.1%}、"
          f"候補で解決 {r['selected']}、未解決 {r['unresolved']}、除外 {r['skipped']}", flush=True)


def run(names, llm=False, learn=True):
    mode = ("llm" if llm else "dict") + ("-learn" if learn else "-fixed")
    report = {}
    for name in names:
        data = load(name)
        attempts = replay(data, llm, learn)
        report[name] = summarize(json.loads(data), attempts)
        describe(name, report[name])
        (OUT / f"{name}.{mode}.json").write_text(json.dumps(attempts, ensure_ascii=False, indent=1))
    group = "holdout" if tuple(names) == HOLDOUT else "dev"
    (OUT / f"{group}.{mode}.json").write_text(json.dumps(report, indent=2))
    describe("合計", sum((Counter(r) for r in report.values()), Counter()))
    return report


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("--holdout", action="store_true")
    parser.add_argument("--llm", action="store_true")
    parser.add_argument("--no-learn", action="store_true")
    args = parser.parse_args()
    run(HOLDOUT if args.holdout else DEV, args.llm, not args.no_learn)
