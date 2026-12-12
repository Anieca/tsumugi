#!/bin/sh
# 毎日の自走 (scripts/daily.sh) を launchd に登録する: sh scripts/daily-install.sh   外す: sh scripts/daily-install.sh --remove
# 毎日 12:23 に動く。Mac が眠っていて動けなかった日は、起きたときに 1 回動く (電源が切れていた日は動かない)。
set -e
REPO=$(cd "$(dirname "$0")/.." && pwd)
LABEL=com.anieca.tsumugi.daily
PLIST="$HOME/Library/LaunchAgents/$LABEL.plist"
launchctl bootout "gui/$(id -u)/$LABEL" 2>/dev/null || true
if [ "${1:-}" = "--remove" ]; then
  rm -f "$PLIST"
  echo "外した"
  exit 0
fi
mkdir -p "$HOME/Library/LaunchAgents" "$HOME/Library/Logs/tsumugi-daily"
sed -e "s#__REPO__#$REPO#g" -e "s#__HOME__#$HOME#g" "$REPO/Tools/daily/$LABEL.plist" > "$PLIST"
launchctl bootstrap "gui/$(id -u)" "$PLIST"
echo "登録した: 毎日 12:23。ログは ~/Library/Logs/tsumugi-daily/。いますぐ試すなら: launchctl kickstart gui/$(id -u)/$LABEL"
