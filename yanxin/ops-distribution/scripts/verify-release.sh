#!/bin/sh
# 校验发行包：解包 → version → init → doctor。
set -eu

ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd)

# VERSION 可能带 CRLF；去掉所有空白，避免期望路径与实际解包目录不一致。
VERSION=$(tr -d '[:space:]' < "$ROOT/VERSION")
[ -n "$VERSION" ] || { echo "错误：VERSION 为空或不可读" >&2; exit 1; }

PKG="${1:-$ROOT/dist/yanxin-linux-x64.tar.gz}"
TMP=$(mktemp -d "$ROOT/dist/verify.XXXXXX")
trap 'rm -rf "$TMP"' EXIT

echo "解包 $PKG → $TMP"
tar -xzf "$PKG" -C "$TMP"
BIN="$TMP/yanxin-$VERSION/bin/yanxin"
[ -x "$BIN" ] || {
  echo "缺少 bin/yanxin（期望 $BIN）" >&2
  echo "实际顶层目录：" >&2
  ls -1 "$TMP" >&2
  exit 1
}

echo "版本检查："
"$BIN" version --json

echo "初始化数据目录："
"$BIN" init --data-dir "$TMP/data"

echo "doctor："
"$BIN" doctor --data-dir "$TMP/data"
echo "发行包校验通过"
