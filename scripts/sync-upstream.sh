#!/bin/sh
# 上游（mariusarva/skyward-17series-src）出了新 commit 时，把本仓库补丁带过去试一遍。
#
# 用法（在仓库根目录跑）：
#   scripts/sync-upstream.sh                  # 查上游最新 commit，与钉的比
#   scripts/sync-upstream.sh <commit>         # 指定 commit 试打
#   scripts/sync-upstream.sh <commit> --write # 打得进去就写回 upstream.json
#
# 只做本地这一步：查提交、下源码树、试打补丁、报冲突。出包交给 GitHub Actions。
set -eu

UP=mariusarva/skyward-17series-src
ROOT=$(cd "$(dirname "$0")/.." && pwd)
cd "$ROOT"

WANT="${1:-}"
WRITE=no
[ "${2:-}" = "--write" ] && WRITE=yes

PINNED=$(python3 -c "import json;print(json.load(open('upstream.json'))['base']['commit'])")
if [ -z "$WANT" ]; then
  WANT=$(curl -fsSL "https://api.github.com/repos/$UP/commits/main" \
    | python3 -c "import json,sys;print(json.load(sys.stdin)['sha'])")
fi
[ -n "$WANT" ] || { echo "查不到上游提交" >&2; exit 1; }

echo "钉的：$PINNED"
echo "要试：$WANT"
[ "$PINNED" = "$WANT" ] && { echo "已经是最新，没什么要做的"; exit 0; }

WORK="$ROOT/build/sync"
rm -rf "$WORK"; mkdir -p "$WORK/src"

echo "== 1/3 取上游源码树 $WANT"
URL="https://codeload.github.com/$UP/tar.gz/$WANT"
if ! curl -fL --retry 1 --connect-timeout 20 --max-time 120 -o "$WORK/upstream.tar.gz" "$URL"; then
  echo "   直连太慢，改走 gh-proxy"
  rm -f "$WORK/upstream.tar.gz"
  curl -fL --retry 3 --connect-timeout 20 -o "$WORK/upstream.tar.gz" "https://gh-proxy.com/$URL"
fi
tar xzf "$WORK/upstream.tar.gz" -C "$WORK/src" --strip-components=1

echo "== 2/3 试打本仓库补丁"
cd "$WORK/src"
git init -q
git config user.email "local@local"
git config user.name "local"
if git apply --check ../../../patches/skyward-nuwa-extra.patch 2> "$WORK/conflict.log"; then
  echo "   补丁打得进去"
  echo "== 3/3 设备配置差异（CI 会用本仓库那份覆盖，注意上游是否也要跟进）"
  diff -u devices/nuwa.toml "$ROOT/devices/nuwa.toml" | head -60 || true
  if [ "$WRITE" = yes ]; then
    python3 - "$ROOT/upstream.json" "$WANT" <<'PY'
import json, sys
p, sha = sys.argv[1], sys.argv[2]
d = json.load(open(p))
d['base']['commit'] = sha
open(p, 'w').write(json.dumps(d, ensure_ascii=False, indent=2) + "\n")
PY
    echo "   已写回 upstream.json"
  fi
else
  echo "   有冲突：" >&2
  cat "$WORK/conflict.log" >&2
  exit 1
fi
