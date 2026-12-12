#!/usr/bin/env python3
"""Swift のコメントを数え、上限 (Tools/refactor/comment-budget.json) を超えたら失敗する。

    python3 Tools/refactor/comments.py check          上限と比べる (release-check から呼ぶ)
    python3 Tools/refactor/comments.py list [ファイル]  コメントを行番号つきで出す
    python3 Tools/refactor/comments.py ratchet        いまの数を上限として書き込む (減らしたあとに呼ぶ)

`// 外部:` と `// 根拠:` ではじまるコメントは数えない。
"""
import json
import os
import sys

ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), "..", ".."))
BUDGET = os.path.join(ROOT, "Tools", "refactor", "comment-budget.json")
DIRS = ["Sources", "Tests"]
ALLOWED = ("外部:", "根拠:")


def comments(text):
    """(行番号, コメントの中身) を返す。文字列リテラルの中の // は数えない。"""
    out = []
    i, n, line = 0, len(text), 1
    while i < n:
        c = text[i]
        if c == "\n":
            line += 1
            i += 1
        elif text.startswith('"""', i):
            j = text.find('"""', i + 3)
            j = n if j < 0 else j + 3
            line += text.count("\n", i, j)
            i = j
        elif c == '"':
            j = i + 1
            while j < n and text[j] not in '"\n':
                j += 2 if text[j] == "\\" else 1
            i = j + 1
        elif text.startswith("//", i):
            j = text.find("\n", i)
            j = n if j < 0 else j
            out.append((line, text[i:j].lstrip("/").strip()))
            i = j
        elif text.startswith("/*", i):
            j = text.find("*/", i + 2)
            j = n if j < 0 else j + 2
            out.append((line, text[i + 2:j - 2].strip()))
            line += text.count("\n", i, j)
            i = j
        else:
            i += 1
    return out


def files():
    for d in DIRS:
        for dirpath, _, names in os.walk(os.path.join(ROOT, d)):
            for name in sorted(names):
                if name.endswith(".swift"):
                    yield os.path.relpath(os.path.join(dirpath, name), ROOT)


def counted(path):
    text = open(os.path.join(ROOT, path), encoding="utf-8").read()
    return [(l, c) for l, c in comments(text) if c and not c.startswith(ALLOWED)]


def counts():
    return {p: len(counted(p)) for p in files()}


def main():
    cmd = sys.argv[1] if len(sys.argv) > 1 else ""
    if cmd == "list":
        targets = sys.argv[2:] or list(files())
        for p in targets:
            for l, c in counted(p):
                print(f"{p}:{l}: {c}")
    elif cmd == "ratchet":
        now = counts()
        json.dump({p: c for p, c in sorted(now.items()) if c}, open(BUDGET, "w", encoding="utf-8"), ensure_ascii=False, indent=1)
        print(f"上限を書き込んだ: 合計 {sum(now.values())}")
    elif cmd == "check":
        budget = json.load(open(BUDGET, encoding="utf-8")) if os.path.exists(BUDGET) else {}
        over = [(p, c, budget.get(p, 0)) for p, c in counts().items() if c > budget.get(p, 0)]
        total = sum(counts().values())
        for p, c, b in over:
            print(f"- ✗ コメントが上限を超えた {p}: {c} (上限 {b})。名前・型・テスト・Lean の性質に移すこと")
        print(f"- コメント: 合計 {total} (上限の合計 {sum(budget.values())})")
        sys.exit(1 if over else 0)
    else:
        print(__doc__)
        sys.exit(2)


if __name__ == "__main__":
    main()
