#!/bin/sh
# 构建 Linux x64 发行包：tar.gz + SHA256SUMS + manifest。
set -eu

ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd)
cd "$ROOT"

# VERSION 可能被 Windows 编辑器写成 CRLF；统一去掉所有空白字符，
# 否则 tar 顶层目录会变成 "yanxin-0.1.0\r"，污染发行包。
VERSION=$(tr -d '[:space:]' < VERSION)
[ -n "$VERSION" ] || { echo "错误：VERSION 为空或不可读" >&2; exit 1; }

DIST="$ROOT/dist"
STAGE="$DIST/yanxin-$VERSION"

export PATH="$HOME/.moon/bin:$PATH"
if [ -z "${MOON_CC:-}" ] && [ -x "$HOME/toolchain/cc-wrapper.sh" ]; then
  export MOON_CC="$HOME/toolchain/cc-wrapper.sh"
fi

echo "1/4 构建 native 二进制..."
./scripts/build-native.sh

echo "2/4 组装发行目录..."
rm -rf "$STAGE"
mkdir -p "$STAGE/bin" "$STAGE/systemd" "$STAGE/installer" "$STAGE/examples"

# monorepo 之后产物在 build/aoye/yanxin/cmd/yanxin/ 下，不能写死路径。
#
# 另外要注意 _build 的位置：本模块在 workspace（moon.work）里构建时，
# `_build` 落在 **workspace 根**（monorepo 根），不在模块目录下。
# 所以两个位置都要找，取最新的那个。
BIN_SRC=""
for BUILD_ROOT in "$ROOT/_build" "$ROOT/../_build"; do
  if [ -d "$BUILD_ROOT/native/release/build" ]; then
    CANDIDATE=$(find "$BUILD_ROOT/native/release/build" -type f \
      -path '*/aoye/yanxin/cmd/yanxin/yanxin.exe' 2>/dev/null | head -n 1 || true)
    if [ -n "$CANDIDATE" ]; then
      BIN_SRC="$CANDIDATE"
      break
    fi
  fi
done
if [ -z "$BIN_SRC" ]; then
  echo "错误：找不到 native 产物 aoye/yanxin/cmd/yanxin/yanxin.exe" >&2
  echo "      已搜索：$ROOT/_build/native/release/build" >&2
  echo "              $ROOT/../_build/native/release/build" >&2
  echo "      先跑 ./scripts/build-native.sh，并确认构建用的 --target-dir" >&2
  exit 1
fi
echo "   二进制：$BIN_SRC"
cp "$BIN_SRC" "$STAGE/bin/yanxin"
chmod +x "$STAGE/bin/yanxin"
cp ops-distribution/systemd/yanxin.service "$STAGE/systemd/"
cp ops-distribution/installer/install.sh ops-distribution/installer/uninstall.sh ops-distribution/installer/upgrade.sh "$STAGE/installer/"
chmod +x "$STAGE"/installer/*.sh
cp examples/config.yml "$STAGE/examples/config.yml" 2>/dev/null || true
echo "$VERSION" > "$STAGE/VERSION"

echo "3/4 打包..."
tar -czf "$DIST/yanxin-linux-x64.tar.gz" -C "$DIST" "yanxin-$VERSION"
(cd "$DIST" && sha256sum "yanxin-linux-x64.tar.gz" > SHA256SUMS)

echo "4/4 生成 manifest..."
cat > "$DIST/release-manifest.json" <<MANIFEST
{"channel":"stable","version":"$VERSION","file":"yanxin-linux-x64.tar.gz"}
MANIFEST

echo "完成：$DIST/yanxin-linux-x64.tar.gz"
cat "$DIST/SHA256SUMS"
