# Tsumugi

[![CI](https://github.com/Anieca/tsumugi/actions/workflows/ci.yml/badge.svg?branch=main)](https://github.com/Anieca/tsumugi/actions/workflows/ci.yml)

Tsumugi は macOS 用の日本語入力メソッドです。変換、予測、学習はすべて Mac 上で行います。

- **ライブ変換**　ローマ字を入力すると、Mozc の辞書と小型言語モデル zenz が文脈に合う変換候補を選びます。
- **予測入力**　直前の文章や読みの傾向から続きを予測します。候補が表示されたら Tab で確定できます。
- **修正候補**　確定後に「CPU の仕様率 → CPU の使用率」のような誤変換や、「をを」のような重複を見つけると、修正を提案します。

![予測入力と変換候補](docs/images/panels.png)

![修正候補](docs/images/correction.png)

[紹介ページ](https://anieca.github.io/tsumugi/) ・ [リリースノート](https://anieca.github.io/tsumugi/releases.html) ・ [設計と実測値](docs/DESIGN.md)

## プライバシー

Tsumugi は入力内容を外部に送信しません。変換や修正のため、カーソル直前の文章を最大 300 文字まで読み取ります。

**学習データと入力記録は別々に管理します。** 保存先は `~/Library/Application Support/Tsumugi/` です。

| 種類 | 保存する内容 | ファイル |
|---|---|---|
| 変換の学習 | 選び直した候補、読みの履歴 | `user_model.json` |
| 英単語の学習 | 大文字を含む語や英字指定した語、かなに戻した回数 | `latin_words.json` |
| 入力記録（初期設定ではオフ） | 入力した文字、削除キーを押した回数、修正前後の文字列、時刻、アプリの ID、Tsumugi のバージョン、改行直前や入力先を離れたときのカーソル直前の文章（最大 300 文字） | `writing/*.jsonl` |
| 操作集計（入力記録と連動） | 日・版・アプリ別の候補操作、提案の結果、変換時間などの件数と分布。集計には本文、候補文字列、キー列を含めません | `writing/metrics-*.json` |

リポジトリで `python3 Tools/eval/observations.py` を実行すると、先読みの採用率や変換の遅延を確認できます。[集計方法](Tools/eval/README.md#操作集計)

メニューバーの「つ」から「学習した内容をすべて消去…」を選ぶと、変換と英単語の学習データを削除できます。入力記録は「入力内容をこの Mac に記録する」で有効にし、「記録した文章を消去…」で削除します。

パスワード欄や[除外対象のアプリ](Sources/TsumugiCore/WritingLog.swift)では入力を記録しません。除外対象を追加するには、次のコマンドの `com.example.app` をアプリの ID に置き換え、実行後に入力メソッドを再起動します。

```sh
defaults write io.github.anieca.inputmethod.Tsumugi writingLogExcludedApps -array-add com.example.app
```

同じ修正候補の表示を抑えるため、修正前後の文字列の組を macOS の設定に保存します。

<details>
<summary>動作確認用のログ</summary>

`defaults write io.github.anieca.inputmethod.Tsumugi ContextProbe -bool YES` を実行し、入力メソッドを再起動すると、`context-probe.log` にアプリの ID、カーソル位置、読み取れた文字数、キーの種類、文節数、修正の提案と適用状況を記録します。本文は記録しません。停止するには `YES` を `NO` に変えて再実行し、入力メソッドを再起動します。

</details>

## インストール (ソースから)

現在は試作段階で、署名済みインストーラは配布していません。

Apple Silicon 搭載の Mac、macOS 13 以降、Xcode（Swift 5.9 以降）、Python 3 が必要です。cmake がない場合は Homebrew でインストールします。
ダウンロードとビルドで 10 分ほどかかり、約 1.5 GB の空き容量が必要です。

```sh
curl -fsSL https://raw.githubusercontent.com/Anieca/tsumugi/main/install.sh | sh
```

ソースを `~/.local/src/tsumugi` に取得し、辞書・モデル・llama.cpp を用意してビルドし、
`~/Library/Input Methods` に入れて入力ソースとして有効にします。終わったらメニューバーの入力メニューから Tsumugi を選びます。
一覧に出ないときは一度ログアウトしてログインし直してください。

- **更新**: 同じコマンドをもう一度実行します。バージョンを指定する場合は、パイプの右側を `TSUMUGI_REF=v0.9.7 sh` に変更します。
- **削除**: `sh ~/.local/src/tsumugi/scripts/uninstall.sh` (学習データと入力記録も削除する場合は `--purge`)
- メニューバーの入力メニューが開かなくなったときは `killall TextInputMenuAgent` で macOS 側のメニューを再起動します。

### 手動でビルドする

```sh
git clone https://github.com/Anieca/tsumugi.git && cd tsumugi
make data      # Mozc 辞書 (約 97MB) と zenz モデル (約 74MB) をダウンロード
make llama     # llama.cpp を取得してビルド (zenz 用の小さなパッチを当てる)
make test      # テスト
make install   # build/Tsumugi.app を作り ~/Library/Input Methods に入れて有効化
```

入力ソースに登録せずに試す場合は、上の手順の `make install` を次のコマンドに置き換えます。

```sh
make playground
```

## 使い方

| キー | 操作 |
|---|---|
| Tab | 表示中の予測候補を確定、または修正候補を適用 |
| Space | 候補一覧を開く。もう一度押すと次の候補へ移動 |
| ← / → | 前後の文節へ移動 |
| Shift + ← / → | 文節を短くする / 長くする。英字だけの文節はローマ字の打鍵 1 文字ずつ調整 |
| Enter / Esc | 確定 / 取り消し |
| F6 / F7（Ctrl + J / Ctrl + K） | ひらがな / カタカナに変換 |
| F10（Ctrl + L） | 末尾の語を英字に変換。繰り返し押すと変換範囲が変わる |

日本語入力で `w` を単独で確定すると全角の「ｗ」になります。文末でも `naruhodow` →「なるほどｗ」のように空白を入れずに確定できます。単独の半角 `w` は Ctrl + L で指定できます。文末の半角を選ぶには Space で候補を開き、← で末尾の文節に移動してください。

日本語入力のまま `2Qnanitukuruka` と打つと「2Q 何作るか」、`NYryokou` と打つと「NY 旅行」になります。「これは API2 です」のように日本語と半角英数字の間にはスペースが入ります。英字と数字が続く「API2」は分割しません。数字に挟まれた `16-17` や `16:00` の記号も半角のままです。

小文字の技術用語は Ctrl + L で英字にして確定すると、次回から英字の候補になります。未学習の小文字は日本語を優先します。`attimein` は「あっちメイン」になり、かなで読めない `docker` や `const` などの登録語は英字で残ります。この自動判定では語を覚えません。英単語の自動判別とスペースの自動挿入は、入力メニューで個別に切り替えられます。

修正候補を使わない場合は、そのまま入力を続けてください。入力先の文章を読み取れないアプリでは修正候補を表示しません。

## 変換品質の評価

`make quality` で、第一候補の正解率、英字の誤判定、省打鍵率、入力処理時間の p95 を測定できます。個人の入力履歴は使いません。
初回に `make longform-data` で公開文書の読みを作成し（要 uv）、`make longform` で 1,000 文字あたりの手動修正回数を測定できます。
修正前に `make quality-baseline`、修正後に `make quality-check` を実行すると、同じデータで成績を比較できます。

[評価データの作り方と採否基準](Tools/eval/README.md)

## 開発用 CLI

`make build` でビルドしてから実行します。

```sh
.build/release/tsumugi-cli convert きょうはいいてんきですね      # 辞書だけで変換
.build/release/tsumugi-cli llm こうせいをかくにんする "原稿の誤字を直したので、"  # LLM + 検証
.build/release/tsumugi-cli predict ありがとうご                  # 続きの予測と確率
.build/release/tsumugi-cli type kyouha "<space>" "<enter>"       # 打鍵を流す
.build/release/tsumugi-cli eval -v                               # 先読みの省打鍵率と的中率を測る
.build/release/tsumugi-cli proofread Tools/eval/proofread.txt    # 修正候補を表示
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
| `Sources/TsumugiUI` | 候補リストと予測候補・修正候補、キー対応 |
| `Sources/TsumugiIME` | InputMethodKit の入力メソッド本体 |
| `Sources/TsumugiPlayground` | 登録なしで試せるウインドウ |
| `Tools/build_dict.py` | Mozc 辞書 → バイナリ辞書 |

## ライセンス

Tsumugi のソースコードは [MIT License](LICENSE)。

ビルド時にダウンロードして同梱する辞書・モデル・推論ライブラリは、それぞれのライセンスに従います (辞書は BSD 3-Clause、zenz モデルは CC BY-SA 4.0、llama.cpp は MIT)。
詳細は [NOTICE.md](NOTICE.md)。ビルドした Tsumugi.app を再配布するときは、これらの表示を必ず含めてください。

変換モデル [zenz](https://huggingface.co/Miwa-Keita/zenz-v3.2-small-gguf) (Keita Miwa) と [Mozc](https://github.com/google/mozc) に感謝します。
