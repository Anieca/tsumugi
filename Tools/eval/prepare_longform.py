"""uv run --with janome==0.5.0 python Tools/eval/prepare_longform.py"""
import hashlib
import html
import json
from pathlib import Path
import re
import subprocess

from janome.tokenizer import Tokenizer

OUT = Path(__file__).resolve().parents[2] / "build/longform"
SOURCES = {
    "melos": "https://www.aozora.gr.jp/cards/000035/files/1567_14913.html",
    "spider": "https://www.aozora.gr.jp/cards/000879/files/92_14545.html",
    "mdn": "https://developer.mozilla.org/ja/docs/Web/JavaScript/Guide/Grammar_and_types",
    "botchan": "https://www.aozora.gr.jp/cards/000148/files/752_14964.html",
}
JA = "ぁ-ゖァ-ヺー一-鿿々"
EN = "a-zA-Z0-9"
BOUNDARY = rf"(?<=[{JA}])(?=[{EN}])|(?<=[{EN}])(?=[{JA}])"
KANA = str.maketrans({i: i - 96 for i in range(ord("ァ"), ord("ヶ") + 1)})


def extract(name, page):
    ruby = {}
    if name == "mdn":
        main = page.split("<main ", 1)[1].split("</main>", 1)[0]
        body = "\n".join(re.findall(r"<p>(.*?)</p>", main, re.S))
        body = body[body.index("この節では"):]
    else:
        body = page.split('class="main_text">', 1)[1].split('class="bibliographical_information"', 1)[0]
        body = re.sub(r'<img [^>]*1-87-71.png[^>]*>', '犍', body)
        if '<img ' in body:
            raise ValueError("未対応の外字があります")
        body = re.sub(r"<h[1-6].*?</h[1-6]>", "", body, flags=re.S)

        def annotate(match):
            marker = chr(0xe000 + len(ruby))
            ruby[marker] = match.groups()
            return marker

        body = re.sub(r"<ruby><rb>([^<]+)</rb><rp>（</rp><rt>([^<]+)</rt><rp>）</rp></ruby>", annotate, body)
    text = html.unescape(re.sub(r"<[^>]+>", "", body))
    text = re.sub(rf"(?<=[{JA}])[ \t]+(?=[{EN}])|(?<=[{EN}])[ \t]+(?=[{JA}])", "", text)
    text = re.sub(r"[A-Za-z]*[À-ÿ][A-Za-z]*", lambda m: " " + m[0] + " ", text)
    return text, ruby


def prepare(name, page, tokenizer, limit=2400):
    text, ruby = extract(name, page)
    rows = []
    size = 0
    prefix = ""
    for part in re.split(rf"([{JA}{EN}_À-ÿ\ue000-\uf8ff]+)", text):
        if not part:
            continue
        if not re.fullmatch(rf"[{JA}{EN}_À-ÿ\ue000-\uf8ff]+", part):
            prefix += part
            continue
        surface, reading = "", ""
        for run in re.findall(rf"[{JA}]+|[{EN}_]+|.", part):
            if run in ruby:
                word, kana = ruby[run]
            elif run.isascii():
                word = kana = run
            else:
                word = run
                kana = "".join(t.surface if t.reading == "*" or re.fullmatch("[ぁ-ゖァ-ヺー]+", t.surface)
                               else t.reading for t in tokenizer.tokenize(run))
            surface += word
            reading += kana.translate(KANA)
        for original, kana in {"犍陀多": "かんだた", "警吏": "けいり", "此": "こ", "泣声": "なきごえ"}.items():
            reading = reading.replace(original, kana)
        if name == "botchan":
            reading = reading.replace("しょうきょうのとき", "こどものとき")
        if name == "mdn":
            reading = reading.replace("このふしでは", "このせつでは")
        reason = ""
        if re.search("[À-ÿ]", surface):
            reason = "unsupported"
        elif not re.search(rf"[{JA}]", surface):
            reason = "ascii"
        elif not re.fullmatch(rf"[ぁ-ゖー{EN}_]+", reading):
            reason = "unknown"
        elif len(reading) > 80:
            reason = "length"
        rows.append(dict(prefix=prefix, target=re.sub(BOUNDARY, " ", surface), reading=reading, skip=reason))
        prefix = ""
        size += len(surface)
        if size >= limit:
            break
    if size < 1000:
        raise ValueError(f"{name}: 本文を抽出できません")
    return rows


def main():
    OUT.mkdir(parents=True, exist_ok=True)
    tokenizer = Tokenizer()
    for name, url in SOURCES.items():
        page = OUT / (name + ".html")
        if not page.exists():
            raw = subprocess.check_output(["curl", "-fsSL", "--max-time", "60", url])
            page.write_bytes(raw)
        rows = prepare(name, page.read_text(encoding="utf-8" if name == "mdn" else "cp932"), tokenizer)
        data = json.dumps(rows, ensure_ascii=False, sort_keys=True, indent=1).encode()
        print(name, len(rows), hashlib.sha256(data).hexdigest())
        (OUT / (name + ".json")).write_bytes(data)


if __name__ == "__main__":
    main()
