"""技術文書の再入力と、直接補完の廃止後も使う zenz の固定評価。"""
import argparse
import hashlib
import json
import os
import subprocess

from longform import CLI, ROOT, describe, load, replay, summarize


def predict():
    corpus = ROOT / "Tools/eval/corpus-habit.tsv"
    model = ROOT / "vendor/models/zenz-v3.2-small-Q5_K_M.gguf"
    for path, digest in [
        (corpus, "aa9c3d15d8e198df3bc6cc8f60dd01d915a5850e4fee8285b68654fa33038548"),
        (model, "29c223d4c23327b80fd13ebb5ab2555057a46317997d5da391584ffbef0db673"),
    ]:
        if hashlib.sha256(path.read_bytes()).hexdigest() != digest:
            raise SystemExit(f"固定評価の条件を確認してください。{path.name} が変わりました")
    env = {k: v for k, v in os.environ.items() if not k.startswith(("TSUMUGI_", "MX_"))}
    env["TSUMUGI_EVAL_LEARN"] = "1"
    return json.loads(subprocess.check_output([CLI, "eval", "--json", corpus], cwd=ROOT, env=env))


def regressions(first, second, prediction):
    for label, row, manual, unresolved in [("初回", first, 30, 5), ("再入力", second, 14, 4)]:
        if (row["units"], row["input_keys"]) != (175, 4814):
            yield label + "の評価対象が変化"
        if row["manual"] > manual or row["unresolved"] > unresolved:
            yield label + "が v0.13.0 より悪化"
    if prediction["model"] != 1 or prediction["base"] != 520 or not prediction["shown"]:
        yield "zenz の評価条件が不一致"
    for key, limit in {"keys": 313, "wrong": 17, "misconverted": 2}.items():
        if prediction[key] > limit:
            yield "zenz " + key + " が v0.14.0 より悪化"


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--check", action="store_true")
    args = parser.parse_args()
    rows = json.loads(load("mdn"))
    attempts = replay(json.dumps(rows * 2).encode())
    first = summarize(rows, attempts[:len(rows)])
    second = summarize(rows, attempts[len(rows):])
    describe("初回", first)
    describe("再入力", second)
    if args.check:
        prediction = predict()
        print("zenz", prediction)
        errors = list(regressions(first, second, prediction))
        if errors:
            raise SystemExit(" / ".join(errors))


if __name__ == "__main__":
    main()
