.PHONY: replay longform-data longform quality quality-baseline quality-check all data llama typo-model dict build test spec release-check ci app install uninstall playground clean

all: app

data:            ## 辞書とモデルをダウンロード
	sh scripts/fetch-data.sh

llama:           ## llama.cpp をビルド
	sh scripts/build-llama.sh

typo-model:      ## (試作) 誤字検出モデルを Core ML に変換して vendor/models/typo-detector に置く (要 uv)
	uv run --python 3.12 --with torch --with "transformers>=5" --with coremltools python Tools/convert_typo_detector.py 130m vendor/models/typo-detector

dict: build/system.dict

build/system.dict: Tools/build_dict.py
	mkdir -p build
	python3 Tools/build_dict.py vendor/mozc build/system.dict

build: dict      ## すべてビルド
	swift build -c release

longform-data:
	uv run --with janome==0.5.0 python Tools/eval/prepare_longform.py

longform: dict
	swift build -c release --product tsumugi-cli
	python3 -B Tools/eval/longform.py $(LONGFORM_FLAGS)

quality quality-baseline quality-check: dict
	swift build -c release --product tsumugi-cli
	python3 -B Tools/eval/quality.py $(if $(filter quality,$@),measure,$(patsubst quality-%,%,$@))
	$(if $(filter quality-check,$@),python3 -B Tools/eval/retype.py --check)

test: dict       ## テスト
	swift test

spec:            ## Lean の仕様を検査し、Swift と突き合わせる期待値を書き出す (要 elan)
	cd spec && lake build && lake exe gen-vectors composer > vectors/composer.json && lake exe gen-vectors session > vectors/session.json

release-check: dict ## リリース前の検査 (テスト・Lean・打鍵シナリオ・前の版との候補の比較・速さ)
	sh scripts/release-check.sh

ci: dict         ## CI (GitHub Actions の macOS) で回す分の release-check
	sh scripts/release-check.sh --ci

app: dict        ## build/Tsumugi.app を作る
	sh scripts/build-app.sh

install: app     ## 入力メソッドとしてインストール
	sh scripts/install.sh

uninstall:       ## 入力メニューから外して削除 (学習内容は残す)
	sh scripts/uninstall.sh

playground: build ## 登録なしで試せるウインドウを開く
	.build/release/TsumugiPlayground

clean:
	rm -rf .build build

replay: dict
	python3 -B Tools/eval/replay.py
