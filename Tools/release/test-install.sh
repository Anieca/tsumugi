#!/bin/sh
set -eu
cd "$(dirname "$0")/../.."
ROOT=$(pwd)
STATE=$(mktemp -d)
trap 'rm -rf "$STATE"' EXIT
fail() { echo "test-install: $*"; exit 1; }

BIN="$STATE/bin"
mkdir -p "$BIN"
for t in sh cat cut awk dirname mkdir rm cp grep python3; do ln -s "$(PATH=/usr/bin:/bin command -v $t || command -v $t)" "$BIN/$t"; done
stub() { printf '#!/bin/sh\n%s\n' "$2" > "$BIN/$1"; chmod +x "$BIN/$1"; }
unstub() { rm -f "$BIN/$1"; }
CALLS="$STATE/calls"
export CALLS
stub pkill 'echo "pkill $*" >> "$CALLS"'

W="$STATE/work"
H="$STATE/home"
mkdir -p "$W/scripts" "$W/build/Tsumugi.app/Contents/MacOS" "$H"
cp scripts/install.sh scripts/uninstall.sh "$W/scripts/"
cp install.sh "$W/"
printf '#!/bin/sh\necho "TsumugiIME $*" >> "$CALLS"\n' > "$W/build/Tsumugi.app/Contents/MacOS/TsumugiIME"
chmod +x "$W/build/Tsumugi.app/Contents/MacOS/TsumugiIME"
APP="$H/Library/Input Methods/Tsumugi.app"
DATA="$H/Library/Application Support/Tsumugi"

run() {  # run <スクリプト> [引数...] → 終了コードを code、出力を out に入れる
  rm -f "$CALLS"; touch "$CALLS"
  code=0
  out=$(HOME="$H" PATH="$BIN" sh "$@" 2>&1) || code=$?
}

for s in scripts/install.sh scripts/uninstall.sh install.sh; do
  run "$W/$s" --help
  [ "$code" = 0 ] || fail "$s --help: 終了コード 0 のはずが $code"
  echo "$out" | grep -q "使い方" || fail "$s --help: 使い方を出さない"
  run "$W/$s" --nope
  [ "$code" = 2 ] || fail "$s 知らない引数: 終了コード 2 のはずが $code"
done
run "$W/install.sh" --help
echo "$out" | grep -q TSUMUGI_DIR && echo "$out" | grep -q TSUMUGI_REF || fail "install.sh --help: 環境変数を説明しない"

# --- scripts/install.sh ---
mkdir -p "$APP" && echo old > "$APP/old"
run "$W/scripts/install.sh"
[ "$code" = 0 ] || fail "install.sh: 終了コード $code: $out"
[ -x "$APP/Contents/MacOS/TsumugiIME" ] || fail "install.sh: Tsumugi.app を入れない"
[ ! -e "$APP/old" ] || fail "install.sh: 前の Tsumugi.app を置き換えない"
grep -qx "pkill -x TsumugiIME" "$CALLS" || fail "install.sh: 動いている TsumugiIME を止めない"
grep -qx "TsumugiIME --register" "$CALLS" || fail "install.sh: 入力ソースとして登録しない"
mv "$W/build/Tsumugi.app" "$W/build/Tsumugi.app.bak"
run "$W/scripts/install.sh"
[ "$code" = 1 ] || fail "build/Tsumugi.app がないとき終了コード 1 のはずが $code"
[ -x "$APP/Contents/MacOS/TsumugiIME" ] || fail "build/Tsumugi.app がないのに、入っている Tsumugi.app を消した"
echo "$out" | grep -q "make app" || fail "build/Tsumugi.app がないとき make app を案内しない"
mv "$W/build/Tsumugi.app.bak" "$W/build/Tsumugi.app"

# --- scripts/uninstall.sh ---
mkdir -p "$DATA" && echo learned > "$DATA/learned"
run "$W/scripts/uninstall.sh"
[ "$code" = 0 ] || fail "uninstall.sh: 終了コード $code"
[ ! -e "$APP" ] || fail "uninstall.sh: Tsumugi.app を消さない"
[ -f "$DATA/learned" ] || fail "uninstall.sh: --purge なしで学習内容を消した"
grep -qx "TsumugiIME --unregister" "$CALLS" || fail "uninstall.sh: 入力メニューから外さない"
run "$W/scripts/uninstall.sh"
[ "$code" = 0 ] || fail "uninstall.sh: 入っていないときも終了コード 0 のはずが $code"
run "$W/scripts/uninstall.sh" --purge
[ "$code" = 0 ] && [ ! -e "$DATA" ] || fail "uninstall.sh --purge: 学習内容を消さない"
mkdir -p "$DATA" && echo learned > "$DATA/learned"
run "$W/scripts/uninstall.sh" --purg
[ "$code" = 2 ] && [ -f "$DATA/learned" ] || fail "uninstall.sh の打ち間違えた引数で学習内容を消した"

# --- install.sh の前提の確認 ---
mac() {  # mac <OS> <CPU> <macOS の版> <空き GB>
  stub uname "case \$1 in -s) echo $1 ;; -m) echo $2 ;; esac"
  stub sw_vers "echo $3"
  stub df "printf 'Filesystem 1G-blocks Used Available Capacity\n/dev/disk 500 100 $4 20%%\n'"
}
stub xcode-select 'exit 0'
stub swift 'exit 0'
stub cmake 'exit 0'
stub git 'echo "git $*" >> "$CALLS"; exit 1'
expect_stop() {  # expect_stop <理由> <出力に含む文>
  run "$W/install.sh"
  [ "$code" = 1 ] || fail "install.sh $1: 終了コード 1 のはずが $code"
  echo "$out" | grep -q "$2" || fail "install.sh $1: 「$2」を出さない: $out"
  ! grep -q "^git" "$CALLS" || fail "install.sh $1: 前提を満たさないのにソースを取りにいく"
}
mac Linux arm64 14.5 50;  expect_stop "macOS 以外" "macOS 専用"
mac Darwin x86_64 14.5 50; expect_stop "Intel の Mac" "Apple Silicon"
mac Darwin arm64 12.7 50; expect_stop "macOS 12" "macOS 13 以降"
mac Darwin arm64 14.5 1;  expect_stop "空きが 1GB" "現在 1GB"
mac Darwin arm64 14.5 50
stub xcode-select 'exit 1'; expect_stop "Xcode なし" "xcode-select --install"
stub xcode-select 'exit 0'
unstub swift; expect_stop "swift なし" "swift が見つかりません"
stub swift 'exit 0'
unstub cmake; expect_stop "cmake も brew もなし" "cmake が見つかりません"
stub brew 'echo "brew $*" >> "$CALLS"'
TSUMUGI_DIR="$STATE/src" run "$W/install.sh"
grep -qx "brew install cmake" "$CALLS" || fail "install.sh: cmake がなく brew があるとき brew で入れない"
grep -q "^git clone" "$CALLS" || fail "install.sh: 前提を満たすのにソースを取りにいかない: $out"
echo "test-install: 通った"
