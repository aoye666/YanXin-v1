#!/bin/sh
# 构建 Linux x64 发行包：tar.gz + SHA256SUMS + manifest。
set -eu

ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd)
cd "$ROOT"

# VERSION 可能被 Windows 编辑器写成 CRLF；统一去掉所有空白字符，
# 否则 tar 顶层目录会变成 "yanxin-0.1.0\r"，污染发行包。
VERSION=$(tr -d '[:space:]' < VERSION)
[ -n "$VERSION" ] || { echo "错误：VERSION 为空或不可读" >&2; exit 1; }

# 产物目录与 moon 的构建目录都可覆盖（CI / 磁盘紧张时用）。
DIST="${DIST:-$ROOT/dist}"
TARGET_DIR="${TARGET_DIR:-}"

export PATH="$HOME/.moon/bin:$PATH"
if [ -z "${MOON_CC:-}" ] && [ -x "$HOME/toolchain/cc-wrapper.sh" ]; then
  export MOON_CC="$HOME/toolchain/cc-wrapper.sh"
fi

# 发行包里带 GIT_SHA：`yanxin version` 运行时从包里读它（包里没有 .git）。
# 读不到就报错退出，不让发行包带着假 sha 出去。
GIT_SHA="${GIT_SHA:-}"
if [ -z "$GIT_SHA" ]; then
  GIT_SHA=$(git -C "$ROOT" rev-parse HEAD 2>/dev/null || true)
fi
[ -n "$GIT_SHA" ] || {
  echo "错误：读不到 git sha（不是 git 工作树？）。" >&2
  echo "      请在 git 工作树里构建，或显式设置 GIT_SHA=<提交 sha>。" >&2
  exit 1
}
case "$GIT_SHA" in
  *[!0-9a-fA-F]*)
    echo "错误：GIT_SHA 不是十六进制提交 sha：$GIT_SHA" >&2
    exit 1
    ;;
esac
[ "${#GIT_SHA}" -ge 7 ] || { echo "错误：GIT_SHA 太短（至少 7 位）：$GIT_SHA" >&2; exit 1; }
if git -C "$ROOT" rev-parse --is-inside-work-tree >/dev/null 2>&1; then
  if [ -n "$(git -C "$ROOT" status --porcelain --untracked-files=no 2>/dev/null || true)" ]; then
    echo "警告：工作树有未提交改动；GIT_SHA 记的是 HEAD 提交（$GIT_SHA），不代表这些改动" >&2
  fi
fi

echo "1/4 构建 native 二进制..."
if [ -n "$TARGET_DIR" ]; then
  ./scripts/build-native.sh --target-dir "$TARGET_DIR"
else
  ./scripts/build-native.sh
fi

echo "2/4 组装发行目录..."
STAGE="$DIST/yanxin-$VERSION"
mkdir -p "$DIST"
rm -rf "$STAGE"
mkdir -p "$STAGE/bin" "$STAGE/systemd" "$STAGE/installer" "$STAGE/examples"

# monorepo 之后产物在 build/aoye/yanxin/cmd/yanxin/ 下，不能写死路径。
#
# 另外要注意 _build 的位置：本模块在 workspace（moon.work）里构建时，
# `_build` 落在 **workspace 根**（monorepo 根），不在模块目录下。
# 所以两个位置都要找；给了 TARGET_DIR 就只认它。
BIN_SRC=""
for BUILD_ROOT in ${TARGET_DIR:+"$TARGET_DIR"} "$ROOT/_build" "$ROOT/../_build"; do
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
  [ -n "$TARGET_DIR" ] && echo "              $TARGET_DIR/native/release/build" >&2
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
printf '%s\n' "$VERSION" > "$STAGE/VERSION"
printf '%s\n' "$GIT_SHA" > "$STAGE/GIT_SHA"

echo "3/4 打包..."
tar -czf "$DIST/yanxin-linux-x64.tar.gz" -C "$DIST" "yanxin-$VERSION"
if command -v sha256sum >/dev/null 2>&1; then
  SHA=$(cd "$DIST" && sha256sum "yanxin-linux-x64.tar.gz" | cut -d' ' -f1)
  (cd "$DIST" && sha256sum "yanxin-linux-x64.tar.gz" > SHA256SUMS)
elif command -v shasum >/dev/null 2>&1; then
  SHA=$(cd "$DIST" && shasum -a 256 "yanxin-linux-x64.tar.gz" | cut -d' ' -f1)
  (cd "$DIST" && shasum -a 256 "yanxin-linux-x64.tar.gz" > SHA256SUMS)
else
  echo "错误：找不到 sha256sum / shasum，无法生成 SHA256SUMS" >&2
  exit 1
fi

echo "4/4 生成 manifest..."
# download 默认指向 GitHub Release；内网镜像用 DOWNLOAD_BASE_URL 覆盖。
DOWNLOAD_BASE_URL="${DOWNLOAD_BASE_URL:-https://github.com/aoye666/yanxin/releases/download}"
case "$DOWNLOAD_BASE_URL" in
  *\"* | *\\*)
    echo "错误：DOWNLOAD_BASE_URL 含有非法字符：$DOWNLOAD_BASE_URL" >&2
    exit 1
    ;;
esac
if [ "$(printf '%s' "$DOWNLOAD_BASE_URL" | wc -l)" != "0" ]; then
  echo "错误：DOWNLOAD_BASE_URL 不能跨行：$DOWNLOAD_BASE_URL" >&2
  exit 1
fi
DOWNLOAD="$DOWNLOAD_BASE_URL/v$VERSION/yanxin-linux-x64.tar.gz"
cat > "$DIST/release-manifest.json" <<MANIFEST
{"channel":"stable","version":"$VERSION","file":"yanxin-linux-x64.tar.gz","download":"$DOWNLOAD","sha256":"$SHA"}
MANIFEST

echo "完成：$DIST/yanxin-linux-x64.tar.gz"
echo "git sha：$GIT_SHA"
cat "$DIST/SHA256SUMS"
