#!/bin/sh
# 前の版に戻す: sh scripts/rollback.sh <版>   (例: sh scripts/rollback.sh 0.8.0)
# その版のタグから入力メソッドを作り直して入れ直す (この Mac の入力メソッドだけを戻す。学習内容はそのまま)。
# 公開した版そのものを取り下げるときは、別に git revert して新しい版を出す。
set -e
cd "$(dirname "$0")/.."
V="$1"
[ -n "$V" ] || { echo "使い方: sh scripts/rollback.sh <版>"; git tag --sort=-v:refname | head -5; exit 2; }
git rev-parse -q --verify "refs/tags/v$V" >/dev/null || { echo "タグ v$V がない"; exit 1; }
D="build/rollback/v$V"
if [ ! -d "$D" ]; then
  git worktree add -q --detach "$D" "v$V"
  ln -s "$PWD/vendor" "$D/vendor"
  mkdir -p "$D/build"
  cp build/system.dict "$D/build/system.dict"
fi
(cd "$D" && sh scripts/build-app.sh && sh scripts/install.sh)
echo "v$V に戻した"
