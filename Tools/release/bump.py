#!/usr/bin/env python3
"""python3 Tools/release/bump.py <バージョン番号> [--notes]

--notes は docs/releases.html から GitHub Release の本文を標準出力に書き出す。
"""
import datetime
import os
import re
import sys

ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), "..", ".."))


def path(*p):
    return os.path.join(ROOT, *p)


def read(p):
    with open(path(p), encoding="utf-8") as f:
        return f.read()


def write(p, s):
    with open(path(p), "w", encoding="utf-8") as f:
        f.write(s)


def section(changelog, version):
    m = re.search(r"^## \[" + re.escape(version) + r"\][^\n]*\n(.*?)(?=^## \[|\Z)", changelog, re.S | re.M)
    return m.group(1).strip() if m else None


def release_body(page, version):
    articles = re.findall(r'<article class="release" id="v' + re.escape(version) + r'">(.*?)</article>', page, re.S)
    if len(articles) != 1:
        sys.exit(f"docs/releases.html に v{version} の記事が 1 件必要です")
    article = articles[0]
    internal = re.search(r'<p class="internal">([^<]+)</p>', article)
    if internal and not re.search(r'<(?:h3|ul|li)>', article):
        summary = internal[1].strip()
        if summary.endswith("。") and summary.count("。") == 1:
            return summary
        sys.exit(f"v{version} の開発上の変更は 1 文にまとめてください")
    heading = re.search(r'<h3>(.+?)</h3>', article, re.S)
    items = re.findall(r'<li>(.+?)</li>', article, re.S)
    if internal or not heading or not items:
        sys.exit(f"v{version} の変更点を見出しと箇条書きで記載してください")
    lines = ["## " + heading[1].strip(), ""]
    for item in items:
        item = re.sub(r'<span class="kind \w+">([^<]+)</span>\s*', r'**\1** ', item.strip())
        lines.append("- " + item)
    return "\n".join(lines)


def notes(version):
    body = release_body(read("docs/releases.html"), version)
    return (body + "\n\n---\n[インストール手順](https://anieca.github.io/tsumugi/#install)のコマンドを再実行すると最新版に更新できます。"
            f"v{version} をインストールする場合は、末尾の `| sh` を `| TSUMUGI_REF=v{version} sh` に変更してください。\n\n"
            "以前のバージョンに戻すには、リポジトリ内で `sh scripts/rollback.sh <バージョン番号>` を実行してください。番号に v は付けません。\n")


def bump(version):
    if not re.fullmatch(r"\d+\.\d+\.\d+", version):
        sys.exit("版は 1.2.3 の形で")
    today = datetime.date.today().isoformat()

    log = read("CHANGELOG.md")
    m = re.search(r"^## \[Unreleased\]\n(.*?)(?=^## \[)", log, re.S | re.M)
    if not m or not m.group(1).strip():
        sys.exit("CHANGELOG の Unreleased が空")
    unreleased = m.group(1)
    decisions = re.search(r"^### 判断\n(.*?)(?=^### |\Z)", unreleased, re.S | re.M)
    if not decisions or not re.search(r"^- \S", decisions.group(1), re.M):
        sys.exit("CHANGELOG の Unreleased に「### 判断」がない (自分で決めたことと理由を 1 行ずつ書く)")
    if section(log, version) is not None:
        sys.exit(f"CHANGELOG に {version} の節がもうある")
    rel = read("docs/releases.html")
    article = release_body(rel, version)
    if "### 破壊的変更" in unreleased and "**破壊的変更**" not in article:
        sys.exit(f'CHANGELOG に破壊的変更がある: docs/releases.html の v{version} の記事にも <span class="kind chg">破壊的変更</span> で書くこと')
    log = log[:m.start(1)] + f"\n## [{version}] - {today}\n\n" + m.group(1).strip() + "\n\n" + log[m.end(1):]
    write("CHANGELOG.md", log)

    plist = read("Resources/Info.plist")
    plist = re.sub(r"(<key>CFBundleShortVersionString</key><string>)[^<]*", r"\g<1>" + version, plist)
    plist = re.sub(r"(<key>CFBundleVersion</key><string>)(\d+)", lambda x: x.group(1) + str(int(x.group(2)) + 1), plist)
    write("Resources/Info.plist", plist)

    index = read("docs/index.html")
    index = re.sub(r'(<span class="badge">)v\d+\.\d+\.\d+(</span>)', r"\g<1>v" + version + r"\2", index)
    index = re.sub(r"TSUMUGI_REF=v\d+\.\d+\.\d+", "TSUMUGI_REF=v" + version, index)
    write("docs/index.html", index)

    rel = re.sub(r"TSUMUGI_REF=v\d+\.\d+\.\d+", "TSUMUGI_REF=v" + version, rel)
    # 「最新」の印は、この版の記事だけに付ける
    parts = re.split(r'(<article class="release" id="v[^"]+">)', rel)
    out = parts[0]
    for i in range(1, len(parts), 2):
        head, body = parts[i], parts[i + 1]
        latest = f'id="v{version}"' in head
        body = body.replace('<span class="latest">最新</span>', "")
        if latest:
            body = re.sub(r"(<strong>[^<]*)", r'\1<span class="latest">最新</span>', body, count=1)
        out += head + body
    write("docs/releases.html", out)
    print(f"v{version}: CHANGELOG・Info.plist・docs を書き換えた")


if __name__ == "__main__":
    args = [a for a in sys.argv[1:] if not a.startswith("--")]
    if not args:
        sys.exit(__doc__)
    if "--notes" in sys.argv:
        print(notes(args[0]))
    else:
        bump(args[0])
