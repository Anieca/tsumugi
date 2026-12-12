# Tsumugi

[![CI](https://github.com/Anieca/tsumugi/actions/workflows/ci.yml/badge.svg?branch=main)](https://github.com/Anieca/tsumugi/actions/workflows/ci.yml)

ローカル LLM を内蔵した、自作の日本語入力メソッド (macOS)。

- **ライブ変換** — 打ったそばから漢字になる。変換コア (ラティス + Viterbi) は自作、辞書データは Mozc OSS。
- **LLM が文脈で見直す** — 超小型モデル zenz (74MB) が左文脈を読んで同音異義語を選ぶ。1 回 10〜30ms、すべて端末内。
- **Tab で先読みを確定** — 履歴と LLM から、続きが言い切れるときだけ小さく提案する。LLM は書いている文書の文脈と、自分の書き癖を踏まえて予測する。
- **変換の取り違えを後から指摘** — 文がまとまったところで文全体を読み直し、「仕様率 → 使用率」のような同音の取り違えや変換し忘れ、「をを」のような助詞の重複や脱字を見つけて、Tab で直せる。
- **使うほど賢くなる** — 選び直した変換、確定した句、句のつながり、読みの並び (書き癖) を学習する。止められて、消せる。

![先読みと候補](docs/images/panels.png)

![直しの提案](docs/images/correction.png)

紹介ページは [anieca.github.io/tsumugi](https://anieca.github.io/tsumugi/)、版ごとの変更は [リリースノート](https://anieca.github.io/tsumugi/releases.html)。設計の考え方と実測値は [docs/DESIGN.md](docs/DESIGN.md)。

> **いまの状態**: 個人開発の試作段階です。署名済みのインストーラはまだ配布していないため、ソースからビルドして使います。
> Apple Silicon の Mac (M1 以降) で動作を確認しています。

## プライバシー

- 変換・予測・学習はすべて Mac の中で行います。入力内容をネットワークに送る処理はありません。
- 先読みと直しの提案のため、入力先のカーソルより前の文章 (最大 300 字) を読みます。メモリ上で使うだけで、保存しません。
  - 動きを調べたいときは `defaults write io.github.anieca.inputmethod.Tsumugi ContextProbe -bool YES` を実行して入力メソッドを再起動すると、アプリ名・カーソル位置・読めた文字数、打ったキーの種類 (文字キーは「文字」とだけ)、文節数と字数の変化、直しを提案・適用したことを `~/Library/Application Support/Tsumugi/context-probe.log` に記録します (文章そのものは記録しません。ふだんは無効)。
- 見送った直しの提案は、同じものを繰り返さないよう、直す前後の数文字だけをこの Mac の設定に覚えます。
- 学習内容は `~/Library/Application Support/Tsumugi/user_model.json` (本人のみ読み書き可) の 1 ファイルだけです。
- 打った文章そのものは、ふだんは保存しません。入力メニューの「打った文章を記録する」を有効にしたときだけ、入れた文字・削除キーの回数・反映した直し・改行する直前のカーソルの手前の文章 (最大 300 字) を `~/Library/Application Support/Tsumugi/writing/` (本人のみ読み書き可) に残します。文体の直しを作るための材料で、どこにも送りません。パスワード管理アプリでは記録しません (`defaults write io.github.anieca.inputmethod.Tsumugi writingLogExcludedApps -array <アプリの ID>` で足せます)。「記録した文章を消去…」で消せます。
- 入力メニューから学習の一時停止と全消去ができます。パスワード欄では macOS の仕様で Tsumugi は呼ばれません。

## インストール (ソースから)

必要なもの: Apple Silicon の Mac、macOS 13 以降、Xcode (Swift 5.9 以降)、python3、cmake (なければ Homebrew で自動で入れます)。
ダウンロードとビルドで 10 分ほどかかり、約 1.5GB の空きが要ります。

```sh
curl -fsSL https://raw.githubusercontent.com/Anieca/tsumugi/main/install.sh | sh
```

ソースを `~/.local/src/tsumugi` に取得し、辞書・モデル・llama.cpp を用意してビルドし、
`~/Library/Input Methods` に入れて入力ソースとして有効にします。終わったらメニューバーの入力メニューから Tsumugi を選びます。
一覧に出ないときは一度ログアウトしてログインし直してください。

- **更新**: 同じコマンドをもう一度実行する。版を指定するなら `TSUMUGI_REF=v0.2.2` を付ける
- **削除**: `sh ~/.local/src/tsumugi/scripts/uninstall.sh` (学習内容も消すなら `--purge`)
- メニューバーの入力メニューが開かなくなったときは `killall TextInputMenuAgent` で macOS 側のメニューを再起動する

手で進める場合:

```sh
git clone https://github.com/Anieca/tsumugi.git && cd tsumugi
make data      # Mozc 辞書 (約 97MB) と zenz モデル (約 74MB) をダウンロード
make llama     # llama.cpp を取得してビルド (zenz 用の小さなパッチを当てる)
make test      # テスト
make install   # build/Tsumugi.app を作り ~/Library/Input Methods に入れて有効化
```

登録せずに試すだけなら:

```sh
make playground
```

## 使い方

| キー | はたらき |
|---|---|
| 文字 | ローマ字入力。打つそばから変換される |
| Tab | 先読みを確定 / 直しの提案を反映 (どちらも、出ているときだけ) |
| Space | 候補を開く / 次の候補 |
| ← → / Shift+← → | 文節の移動 / 伸縮 |
| Enter / Esc | 確定 / 取り消し |
| F6・F7・F10 (Ctrl+J・K・L) | ひらがな・カタカナ・英数 (英数は、末尾の語を英単語にする。続けて押すと語のはじまりが変わる) |

入力メニュー (メニューバーの「つ」の印) から、先読みの切り替え、直しの提案の切り替え、英数字と日本語のあいだを空けるかの切り替え、英単語を切り替えなしで打つかの切り替え、学習の一時停止、学習内容の消去、打った文章の記録の切り替えと消去ができる。

英単語は、日本語モードのまま続けて打てる。`tabdenaosu` で「Tab で直す」、`NYryokou` で「NY 旅行」。自分が書いたことのある語、大文字ではじめた語、ローマ字にならない綴りを英字とみなす。外れたら英数キーで直すと、次からはその語も自動で英字になる。入力メニューの「英単語を切り替えなしで打つ」で切れる。

直しの提案は、確定して手が止まったときに、いま書いている文に変換の取り違えや書き損じ (助詞の重複、脱字、同じ語の繰り返し) があれば小さく出る。無視して打ち続ければ消え、3 回見送った提案は二度と出ない。
入力先の文章を読めないアプリや、置き換えが正しく働かないアプリでは出ない。助詞の誤りや言い回しには手を出さない。
学習は自動で、候補を選び直して確定した変換、確定した言い回し、続けて打つ句のつながり、読みの並びを覚える。

## 開発用 CLI

```sh
.build/release/tsumugi-cli convert きょうはいいてんきですね      # 辞書だけで変換
.build/release/tsumugi-cli llm こうせいをかくにんする "原稿の誤字を直したので、"  # LLM + 検証
.build/release/tsumugi-cli predict ありがとうご                  # 続きの予測と確率
.build/release/tsumugi-cli type kyouha "<space>" "<enter>"       # 打鍵を流す
.build/release/tsumugi-cli eval -v                               # 先読みの省打鍵率と的中率を測る
.build/release/tsumugi-cli proofread Tools/eval/proofread.txt    # 文を読み直して直しの提案を出す
TSUMUGI_EVAL_LEARN=1 .build/release/tsumugi-cli eval Tools/eval/corpus-habit.tsv  # 学習つきで測る
```

## アプリアイコン

藍色の地に、絹糸で描いた「つ」を合わせ、「ことばを紡ぐ」を表したアイコンです。
元画像は `Resources/AppIcon.png`。`make app` で各サイズの画像から `AppIcon.icns` を生成し、アプリに同梱します。
アイコンだけを再生成する場合は `sh scripts/build-app-icon.sh` を実行してください (macOS 標準の `sips` と `iconutil` を使用)。
メニューバーや切り替え時の表示に出る小さなアイコンは、角丸の四角から同じ「つ」(英字は「A」) を抜いた形で、`scripts/make-icon.swift` が描きます。色は置かれる場所に合わせて macOS が決めます。

## 構成

| 場所 | 中身 |
|---|---|
| `Sources/TsumugiCore` | ローマ字、辞書、変換、学習、入力セッション、読み直し (UI 非依存) |
| `Sources/TsumugiLLM` | llama.cpp で zenz を動かす |
| `Sources/TsumugiTypo` | (試作) 誤字検出モデルを Core ML で動かす。計測用の `tsumugi-cli` だけが使い、入力メソッドには入らない |
| `Sources/TsumugiUI` | 候補リストと先読み・直しのピル、キー対応 |
| `Sources/TsumugiIME` | InputMethodKit の入力メソッド本体 |
| `Sources/TsumugiPlayground` | 登録なしで試せるウインドウ |
| `Tools/build_dict.py` | Mozc 辞書 → バイナリ辞書 |

## ライセンス

Tsumugi のソースコードは [MIT License](LICENSE)。

ビルド時にダウンロードして同梱する辞書・モデル・推論ライブラリは、それぞれのライセンスに従います (辞書は BSD 3-Clause、zenz モデルは CC BY-SA 4.0、llama.cpp は MIT)。
詳細は [NOTICE.md](NOTICE.md)。ビルドした Tsumugi.app を再配布するときは、これらの表示を必ず含めてください。

変換モデル [zenz](https://huggingface.co/Miwa-Keita/zenz-v3.2-small-gguf) (Keita Miwa) と [Mozc](https://github.com/google/mozc) に感謝します。
