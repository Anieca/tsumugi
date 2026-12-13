"""同じ打鍵を基準版と作業ツリーで再生し、初めて異なる操作を報告する。"""
import json
import platform
import subprocess
import tempfile
from pathlib import Path

BASE = "v0.13.0"
CORE = Path("Sources/TsumugiCore")
OUT = Path("build/replay")


def cases():
    for line in Path("Tools/release/scenarios.tsv").read_text().splitlines():
        if line and not line.startswith("#"):
            name, env, keys, _ = line.split("\t")
            settings = {} if env == "-" else dict(item.split("=", 1) for item in env.split(","))
            words = settings.pop("TSUMUGI_WORDS", "")
            spacing = int(not settings.pop("TSUMUGI_NO_SPACING", ""))
            if settings:
                raise ValueError(settings)
            yield name, words, spacing, keys
    for line in Path("Tools/eval/replay.tsv").read_text().splitlines():
        if line and not line.startswith("#"):
            name, keys = line.split("\t")
            yield name, "", 1, keys


def run(label, sources, cases):
    binary = OUT / label
    target = platform.machine() + "-apple-macosx13.0"
    subprocess.run(["swiftc", "-target", target, "-whole-module-optimization", *sources,
                    "Tools/eval/Replay.swift", "-o", binary], check=True)
    data = "".join(f"{words}\t{spacing}\t{keys}\n" for _, words, spacing, keys in cases)
    lines = subprocess.check_output([binary], input=data, text=True).splitlines()
    if len(lines) != len(cases):
        raise ValueError("再生件数が一致しません")
    results = [json.loads(line) for line in lines]
    (OUT / (label + ".json")).write_text(json.dumps(dict(zip([c[0] for c in cases], results)), ensure_ascii=False, indent=2))
    return results


def main():
    OUT.mkdir(parents=True, exist_ok=True)
    rows = list(cases())
    if not rows or len(rows) != len(set(row[0] for row in rows)):
        raise ValueError("シナリオが空または名前が重複しています")
    with tempfile.TemporaryDirectory() as tmp:
        files = subprocess.check_output(["git", "ls-tree", "-r", "--name-only", BASE, CORE], text=True)
        for file in files.splitlines():
            if file.endswith(".swift"):
                (Path(tmp) / Path(file).name).write_bytes(subprocess.check_output(["git", "show", f"{BASE}:{file}"]))
        before = run(BASE, sorted(Path(tmp).glob("*.swift")), rows)
    # 候補の位置が変わっても同じキーを送るため、選択操作は基準版でだけ展開する。
    fixed = [(name, words, spacing, " ".join(f["key"] for f in frames))
             for (name, words, spacing, _), frames in zip(rows, before)]
    after = run("current", sorted(CORE.glob("*.swift")), fixed)
    changed = 0
    for row, a, b in zip(rows, before, after):
        if not a or len(a) != len(b):
            raise ValueError(row[0])
        for i, (left, right) in enumerate(zip(a, b), 1):
            if left != right:
                fields = sorted(k for k in left.keys() | right.keys() if left.get(k) != right.get(k))
                print(f"{row[0]} {i}打目 {left['key']}  {', '.join(fields)}")
                changed += 1
                break
    print(f"{BASE} 比較: {len(rows)} 件、{sum(map(len, before))} 操作、差分 {changed} 件 ({OUT})")
    return int(changed != 0)


if __name__ == "__main__":
    raise SystemExit(main())
