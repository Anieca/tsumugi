#!/bin/sh
set -e
usage() {
  echo "使い方: sh scripts/uninstall.sh [--purge]"
  echo "  入力メニューから外し、~/Library/Input Methods/Tsumugi.app を削除する"
  echo "  学習内容 (~/Library/Application Support/Tsumugi) は残す。--purge を付けると一緒に消す"
}
PURGE=0
case "${1:-}" in
  "") ;;
  --purge) PURGE=1 ;;
  --help|-h) usage; exit 0 ;;
  *) usage; exit 2 ;;
esac
APP="$HOME/Library/Input Methods/Tsumugi.app"
if [ -x "$APP/Contents/MacOS/TsumugiIME" ]; then
  "$APP/Contents/MacOS/TsumugiIME" --unregister || true
fi
pkill -x TsumugiIME 2>/dev/null || true
rm -rf "$APP"
if [ "$PURGE" = 1 ]; then
  rm -rf "$HOME/Library/Application Support/Tsumugi"
  echo "学習内容も削除しました。"
fi
echo "Tsumugi を削除しました。"
