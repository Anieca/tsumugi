#!/usr/bin/env python3
"""リリース前の検査 (make release-check から呼ぶ)。

    python3 Tools/release/check.py scenarios   打鍵シナリオ (プレイグラウンドでの手での確認の代わり)
    python3 Tools/release/check.py compare     前の版と候補を比べる (上位 3 つが変わったら失敗)
    python3 Tools/release/check.py speed       長い入力での 1 打鍵の時間

どれも LLM なし・語彙なし (TSUMUGI_WORDS=) の tsumugi-cli で、辞書だけで決まる振る舞いを見る。
結果は build/release-check/report.md に書き足す。
"""
import os
import re
import subprocess
import sys

ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), "..", ".."))
OUT = os.path.join(ROOT, "build", "release-check")
CLI = os.path.join(ROOT, ".build", "release", "tsumugi-cli")
ENV = dict(os.environ, TSUMUGI_NO_LLM="1", TSUMUGI_WORDS="")


def report(text):
    os.makedirs(OUT, exist_ok=True)
    with open(os.path.join(OUT, "report.md"), "a") as f:
        f.write(text + "\n")
    print(text)


def cli(binary, args, cwd=ROOT, env=None):
    return subprocess.run([binary] + args, cwd=cwd, env=env or ENV, capture_output=True, text=True)


# MARK: シナリオ

def scenarios():
    """Tools/release/scenarios.tsv: 名前 <TAB> 環境変数 (k=v,… または -) <TAB> 打鍵 (空白区切り) <TAB> 確かめること
    確かめること: commit=確定した文字列 / commit^=確定した文字列の頭 / cand9=最後の打鍵のあとの 9 番目の候補 / segments=最後の打鍵のあとの文節 (| 区切り)"""
    failed = 0
    rows = 0
    for line in open(os.path.join(ROOT, "Tools", "release", "scenarios.tsv"), encoding="utf-8"):
        line = line.rstrip("\n")
        if not line or line.startswith("#"):
            continue
        name, envs, keys, expect = line.split("\t")
        env = dict(ENV)
        if envs != "-":
            for kv in envs.split(","):
                k, v = kv.split("=", 1)
                env[k] = v
        rows += 1
        p = cli(CLI, ["type"] + keys.split(" "), env=env)
        out = p.stdout
        kind, want = expect.split("=", 1)
        got = None
        if kind in ("commit", "commit^"):
            commits = re.findall(r"⏎ commit: (.*)", out)
            got = commits[-1] if commits else None
            if kind == "commit^" and got is not None and got.startswith(want):
                got = want
        else:
            shown = [l for l in out.splitlines() if l.startswith("  [")]
            last = shown[-1] if shown else ""
            m = re.match(r"\s*\[(.*?)\](?:\s+候補: (.*?))?(?:\s+… .*)?$", last)
            if m and kind == "segments":
                got = "|".join(s.strip("【】").strip() for s in m.group(1).split("|"))
            elif m and kind == "cand9" and m.group(2):
                cands = [c.lstrip("*").replace("␣", "") for c in m.group(2).split(" ")]
                got = cands[8] if len(cands) > 8 else None
        ok = p.returncode == 0 and got == want
        if not ok:
            failed += 1
            report(f"- ✗ シナリオ `{name}`: `{keys}` → {kind} が `{got}` (期待 `{want}`)")
    report(f"- シナリオ {rows} 件中 {rows - failed} 件が期待どおり")
    return failed == 0


# MARK: 前の版との比較

def last_tag():
    return subprocess.run(["git", "describe", "--tags", "--abbrev=0"], cwd=ROOT, capture_output=True, text=True).stdout.strip()


def baseline_cli(tag):
    """前の版の tsumugi-cli を build/release-check/baseline-<tag> に作る (作ってあれば使い回す)。"""
    d = os.path.join(OUT, "baseline-" + tag)
    binary = os.path.join(d, ".build", "release", "tsumugi-cli")
    if os.path.exists(binary):
        return d, binary
    if not os.path.exists(d):
        subprocess.run(["git", "worktree", "add", "-q", "--detach", d, tag], cwd=ROOT, check=True)
        os.symlink(os.path.join(ROOT, "vendor"), os.path.join(d, "vendor"))
        os.makedirs(os.path.join(d, "build"), exist_ok=True)
        os.symlink(os.path.join(ROOT, "build", "system.dict"), os.path.join(d, "build", "system.dict"))
    subprocess.run(["swift", "build", "-c", "release", "--product", "tsumugi-cli"], cwd=d, check=True, capture_output=True)
    return d, binary


def candidates(binary, cwd, keys):
    """打鍵列を変換して、文節ごとに (文節の並び, 最初のページの候補) を返す。"""
    p = cli(binary, ["type", keys, "<space>"] + ["<right>"] * 12, cwd=cwd)
    res = {}
    for line in p.stdout.splitlines():
        m = re.match(r"\s*\[(.*?)\]\s+候補: (.*?)(?:\s+… .*)?$", line)
        if not m:
            continue
        segs = m.group(1).split("|")
        focus = next((i for i, s in enumerate(segs) if s.startswith("【")), None)
        res.setdefault(focus, (m.group(1), [c.lstrip("*") for c in m.group(2).split(" ")]))
    return res


def compare():
    tag = last_tag()
    if not tag:
        report("- 比べる前の版 (タグ) がない")
        return True
    d, before = baseline_cli(tag)
    inputs = [l for l in cli(CLI, ["keys"]).stdout.split("\n") if l]
    inputs += open(os.path.join(ROOT, "Tools", "release", "compare-extra.txt"), encoding="utf-8").read().split()
    segs = changed = split = appended = 0
    lines = []
    for keys in inputs:
        a, b = candidates(before, d, keys), candidates(CLI, ROOT, keys)
        for f in sorted(set(a) | set(b), key=lambda x: (x is None, x)):
            segs += 1
            if f not in a or f not in b or a[f][0] != b[f][0]:
                split += 1
                lines.append(f"  - 切り分けが変わった `{keys}`: {a.get(f, ('-',))[0]} → {b.get(f, ('-',))[0]}")
                continue
            ca, cb = a[f][1], b[f][1]
            top = ca[:3]
            if cb[:len(top)] != top:
                changed += 1
                lines.append(f"  - 上位 3 つが変わった `{keys}` {a[f][0]}: {top} → {cb[:3]}")
            elif cb != ca:
                appended += 1
    report(f"- {tag} との比較: 文節 {segs} 個。上位 3 つが変わった {changed}、切り分けが変わった {split}、"
           f"上位 3 つより後ろだけ変わった {appended}")
    for l in lines[:40]:
        report(l)
    allowed = os.environ.get("RELEASE_CHECK_ALLOW_TOP") == "1"
    if (changed or split) and allowed:
        report("  - RELEASE_CHECK_ALLOW_TOP=1 なので通す (CHANGELOG の「判断」に理由を書くこと)")
    elif changed or split:
        report("  - ✗ 意図した変化なら、変わった例と理由を CHANGELOG の Unreleased の「### 判断」に書き、"
               "RELEASE_CHECK_ALLOW_TOP=1 make release-check で通す。意図しないなら直す")
    return allowed or (changed == 0 and split == 0)


# MARK: 速さ

def speed(limit_key_ms=150, limit_op_ms=300):
    keys = "".join(l for l in cli(CLI, ["keys"]).stdout.split("\n"))[:60]
    p = cli(CLI, ["type"] + list(keys) + ["<space>"] + ["<right>"] * 10)
    per_key = [int(x) for x in re.findall(r"\[max (\d+)ms/key\]", p.stdout)]
    ops = [int(x) for x in re.findall(r"^<[a-z-]+> \[(\d+)ms\]", p.stdout, re.M)]
    # 最初の数打鍵は辞書と単語表の読み込みを含むので除く
    worst_key = max(per_key[5:] or [0])
    worst_op = max(ops or [0])
    ok = worst_key <= limit_key_ms and worst_op <= limit_op_ms
    report(f"- 速さ ({len(keys)} 打鍵): 1 打鍵の最大 {worst_key}ms (上限 {limit_key_ms})、"
           f"変換・文節の移動の最大 {worst_op}ms (上限 {limit_op_ms}) {'' if ok else '✗'}")
    return ok


if __name__ == "__main__":
    cmd = sys.argv[1] if len(sys.argv) > 1 else ""
    fn = {"scenarios": scenarios, "compare": compare, "speed": speed}.get(cmd)
    if not fn:
        print(__doc__)
        sys.exit(2)
    sys.exit(0 if fn() else 1)
