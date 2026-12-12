#!/usr/bin/env python3
"""公開してよいかの検査: python3 Tools/insights/guard.py <ファイル>... | --diff <起点>

この Mac の入力ログ (~/Library/Application Support/Tsumugi/) と突き合わせ、実際に打った文章の一部や、
選び直した語・かなに直した英単語が含まれていたら失敗する。前の版からの追加行 (と、渡したファイル) を見る。
ログがなければ何もしない (CI など)。一致した文字列は、この端末にだけ出す。
"""
import glob
import json
import os
import subprocess
import sys

DATA = os.path.expanduser("~/Library/Application Support/Tsumugi")
N = 12


def private_texts():
    texts, words = [], set()
    for p in glob.glob(os.path.join(DATA, "writing", "*.jsonl")):
        for line in open(p, encoding="utf-8"):
            try:
                s = json.loads(line).get("s")
            except ValueError:
                continue
            if isinstance(s, str):
                texts.append(s)
    model = os.path.join(DATA, "user_model.json")
    if os.path.exists(model):
        m = json.load(open(model, encoding="utf-8"))
        texts += [s for s in m.get("log") or [] if isinstance(s, str)]
        for rec in (m.get("phrases") or {}).values():
            texts.append(rec.get("surface", ""))
        for reading, items in (m.get("words") or {}).items():
            if len(reading) >= 3:
                words.add(reading)
            for w in items:
                if len(w.get("surface", "")) >= 2:
                    words.add(w["surface"])
    latin = os.path.join(DATA, "latin_words.json")
    if os.path.exists(latin):
        for lower, e in json.load(open(latin, encoding="utf-8")).items():
            if e.get("rejected", 0) > 0 and len(lower) >= 3:
                words.add(lower)
    grams = {t[i:i + N] for t in texts for i in range(len(t) - N + 1)}
    return grams, words


def public(s, ref):
    """すでに公開リポジトリ (ref の時点) にある文字列か。"""
    return subprocess.run(["git", "grep", "-q", "-F", "-e", s, ref, "--", "."], capture_output=True).returncode == 0


def meaningful(s, word=False):
    if word:
        return any(not c.isspace() for c in s)
    japanese = sum(1 for c in s if ord(c) >= 0x3040)
    ascii_alnum = sum(1 for c in s if c.isascii() and c.isalnum())
    return japanese >= 4 or ascii_alnum >= 10


def hits(text, grams, words, ref):
    found = {g for g in {text[i:i + N] for i in range(len(text) - N + 1)} & grams if meaningful(g)}
    found |= {w for w in words if w in text and (len(w) >= 3 or any(ord(c) >= 0x4E00 for c in w))}
    return sorted(s for s in found if not public(s, ref))


def main():
    if not os.path.isdir(DATA):
        print("- 公開の検査: 入力ログがないので省いた")
        return 0
    grams, words = private_texts()
    if sys.argv[1:2] == ["--diff"]:
        base = sys.argv[2]
        diff = subprocess.run(["git", "diff", base, "--unified=0", "--", ".", ":!build"], capture_output=True, text=True).stdout
        text = "\n".join(l[1:] for l in diff.splitlines() if l.startswith("+") and not l.startswith("+++"))
        name = f"{base} からの追加行"
        ref = base
    else:
        text = "\n".join(open(p, encoding="utf-8").read() for p in sys.argv[1:])
        name = " ".join(sys.argv[1:])
        ref = "HEAD"
    found = hits(text, grams, words, ref)
    if found:
        print(f"- ✗ 公開の検査: {name} に、入力ログと一致する文字列が {len(found)} 個ある。合成の例に置き換えること: {found[:10]}")
        return 1
    print(f"- 公開の検査: {name} に入力ログとの一致はない")
    return 0


if __name__ == "__main__":
    sys.exit(main())
