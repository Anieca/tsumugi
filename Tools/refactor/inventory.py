#!/usr/bin/env python3
"""エージェント向けの文書とコメントの棚卸し: python3 Tools/refactor/inventory.py [--record]

文書ごとのバイト数とコメントの数を出し、前回の記録 (Tools/refactor/prose-bytes.json) と比べる。
判断の文書 (CLAUDE.md とスキル) が前回より増えていたら、アブレーションが要ると出す。
--record でいまのバイト数を記録する (リファクタリングを終えるときに呼ぶ)。
"""
import glob
import json
import os
import subprocess
import sys

ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), "..", ".."))
RECORD = os.path.join(ROOT, "Tools", "refactor", "prose-bytes.json")
JUDGMENT = ["CLAUDE.md"] + sorted(os.path.relpath(p, ROOT) for p in glob.glob(os.path.join(ROOT, ".claude", "skills", "*", "SKILL.md")))
OTHER = ["spec/README.md", "README.md", "docs/DESIGN.md"] + sorted(
    os.path.relpath(p, ROOT) for p in glob.glob(os.path.join(ROOT, "spec", "TsumugiSpec", "*.lean")))


def size(p):
    path = os.path.join(ROOT, p)
    return os.path.getsize(path) if os.path.exists(path) else 0


def main():
    now = {p: size(p) for p in JUDGMENT + OTHER}
    before = json.load(open(RECORD)) if os.path.exists(RECORD) else {}
    print("| 文書 | バイト | 前回 |\n|---|---|---|")
    for p in JUDGMENT + OTHER:
        print(f"| {p} | {now[p]} | {before.get(p, '-')} |")
    judged_now = sum(now[p] for p in JUDGMENT)
    judged_before = sum(before.get(p, 0) for p in JUDGMENT)
    print(f"\n判断の文書 (CLAUDE.md とスキル): {judged_now} バイト (前回 {judged_before or '-'})")
    if before and judged_now > judged_before:
        print("→ 前回より増えた: アブレーションが要る (refactor スキルの手順 4)")
    else:
        print("→ 増えていない: アブレーションは要らない")
    print(subprocess.run([sys.executable, os.path.join(ROOT, "Tools", "refactor", "comments.py"), "check"],
                         capture_output=True, text=True).stdout.strip())
    if "--record" in sys.argv:
        json.dump(now, open(RECORD, "w"), indent=1)
        print("記録した")


if __name__ == "__main__":
    main()
