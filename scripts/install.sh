#!/bin/sh
set -e
usage() {
  echo "使い方: sh scripts/install.sh"
  echo "  build/Tsumugi.app (make app で作る) を ~/Library/Input Methods に入れ、入力ソースとして登録・有効化する"
  echo "  前の Tsumugi.app は置き換える。学習内容はそのまま"
}
case "${1:-}" in
  "") ;;
  --help|-h) usage; exit 0 ;;
  *) usage; exit 2 ;;
esac
cd "$(dirname "$0")/.."
[ -x build/Tsumugi.app/Contents/MacOS/TsumugiIME ] || { echo "build/Tsumugi.app がありません。先に make app を実行してください。" >&2; exit 1; }
DEST="$HOME/Library/Input Methods"
mkdir -p "$DEST"
pkill -x TsumugiIME 2>/dev/null || true
rm -rf "$DEST/Tsumugi.app"
cp -R build/Tsumugi.app "$DEST/"
"$DEST/Tsumugi.app/Contents/MacOS/TsumugiIME" --register
echo "入力メニュー (メニューバー) から「Tsumugi」を選ぶと使えます。"
echo "出てこないときは一度ログアウトしてログインし直してください。"
