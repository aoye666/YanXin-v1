#!/bin/sh
# 构建 Linux x64 发行包：tar.gz + SHA256SUMS + manifest。
set -eu

ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd)
cd "$ROOT"
VERSION=$(cat VERSION)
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
cp _build/native/release/build/cmd/yanxin/yanxin.exe "$STAGE/bin/yanxin"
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
