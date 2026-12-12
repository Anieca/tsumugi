---
name: release
description: tsumugi の新しい版を出す。release-check を通し、版を決め、リリースノートの記事を書き、タグ・GitHub Release・この Mac へのインストールまで行う。「リリースして」「版を出して」、または依頼された変更が仕上がって release-check が通ったときに使う。前の版に戻す手順も含む。
---

# 版を出す

判断は CLAUDE.md の原則に従って自分で行い、途中で確認を求めない。破壊的変更や互換性の破壊も厭わない (CLAUDE.md)。人に戻すものはない (1.0.0 にするかどうかも自分で決め、理由を `### 判断` に書く)。

## 1. 変更をコミットして、release-check を通す

1. 変更を意味のまとまりごとにコミットする (main に直接。コミットの末尾に Co-Authored-By を付ける)。
2. CHANGELOG の `## [Unreleased]` に、使う人から見える変更を書く。自分で決めたことは `### 判断` に 1 行ずつ
   (「〜にした。理由は〜」)。CHANGELOG はコミットしなくてよい (版を切るときにまとめてコミットする)。
   破壊的変更 (学習データ・設定・インストール手順の形が変わる、操作の意味が変わる) を入れたら `### 破壊的変更` に、
   何が変わり、使う人が何をすればよいかを書く。リリースノートの記事にも `<span class="kind chg">破壊的変更</span>` で書く。
3. `make release-check` を通す。落ちたら直す。上位の候補が変わったのが意図どおりなら、理由を `### 判断` に書いて
   `RELEASE_CHECK_ALLOW_TOP=1 make release-check`。

## 2. 版を決める

1.0 までは:

- 新しくできるようになったこと・操作感が変わること → minor (0.8.0 → 0.9.0)
- 破壊的変更を含む → minor (1.0 までは minor で出す。1.0 以降なら major)
- 直しただけ → patch (0.8.0 → 0.8.1)

決めた版と理由も `### 判断` に書く。

## 3. リリースノートの記事を書く

`docs/releases.html` の先頭 (いちばん新しい版の `<article>` の前) に、その版の記事を足す。前の版の記事と同じ形:

```html
<article class="release" id="v0.9.0">
  <div class="ver"><strong>0.9.0</strong><time datetime="2026-12-12">2026 年 12 月 12 日</time><br><a class="tag" href="https://github.com/Anieca/tsumugi/tree/v0.9.0">v0.9.0</a></div>
  <div>
    <h3>(この版でいちばん伝えたいこと)</h3>
    <p>(何が変わり、どう使うか。2〜3 文)</p>
    <ul>
      <li><span class="kind new">新機能</span>…</li>   <!-- chg: 改善 / fix: 修正 -->
    </ul>
  </div>
</article>
```

「最新」の印と `TSUMUGI_REF` の版は、次の手順のスクリプトが付け替える。

## 4. 出す

```sh
sh scripts/release.sh 0.9.0
```

CHANGELOG を版の節にし、Info.plist・docs の版を上げてコミット → タグ → push → GitHub Release (本文は CHANGELOG のその版の節。
「判断」もそのまま載る) → `make install` までを行う。前提 (main にいる、release-check が通っている、記事がある) を満たさないと止まる。

最後に、版・GitHub Release の URL (`gh release view v<版> --json url -q .url`)・本文 (`build/release-check/notes-v<版>.md`) を報告する。

## 前の版に戻す

```sh
sh scripts/rollback.sh 0.8.0
```

その版のタグから入力メソッドを作り直し、この Mac に入れ直す (学習内容はそのまま)。公開した版を取り下げるなら、
戻したい変更を `git revert` して新しい patch 版を出す (タグや GitHub Release は消さない)。
