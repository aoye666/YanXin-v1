#!/bin/sh
# 校验发行包：sha256 → 解包 → 内容清单 → version → init → doctor。
set -eu

ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/../.." && pwd)

# VERSION 可能带 CRLF；去掉所有空白，避免期望路径与实际解包目录不一致。
VERSION=$(tr -d '[:space:]' < "$ROOT/VERSION")
[ -n "$VERSION" ] || { echo "错误：VERSION 为空或不可读" >&2; exit 1; }

DIST="${DIST:-$ROOT/dist}"
PKG=""
SUMS=""
SKIP_CHECKSUM=0
while [ "$#" -gt 0 ]; do
  case "$1" in
    --skip-checksum) SKIP_CHECKSUM=1 ;;
    -h|--help)
      echo "用法: verify-release.sh [包路径] [SHA256SUMS 路径] [--skip-checksum]"
      exit 0
      ;;
    -*) echo "未知参数: $1" >&2; exit 2 ;;
    *)
      if [ -z "$PKG" ]; then PKG="$1"; elif [ -z "$SUMS" ]; then SUMS="$1"; else
        echo "多余参数: $1" >&2; exit 2
      fi
      ;;
  esac
  shift
done
[ -n "$PKG" ] || PKG="$DIST/yanxin-linux-x64.tar.gz"
[ -n "$SUMS" ] || SUMS="$(dirname -- "$PKG")/SHA256SUMS"
[ -f "$PKG" ] || { echo "错误：发行包不存在：$PKG" >&2; exit 1; }

if [ "$SKIP_CHECKSUM" = "1" ]; then
  echo "警告：按 --skip-checksum 跳过 sha256 校验"
else
  [ -f "$SUMS" ] || { echo "错误：缺少 SHA256SUMS：$SUMS（--skip-checksum 可跳过）" >&2; exit 1; }
  BASE=$(basename -- "$PKG")
  EXPECTED=""
  while read -r sum file; do
    case "$sum" in
      '#'*) continue ;;
    esac
    file=${file#\*}
    file=${file##*/}
    if [ "$file" = "$BASE" ]; then EXPECTED="$sum"; break; fi
  done < "$SUMS"
  [ -n "$EXPECTED" ] || { echo "错误：$SUMS 里没有 $BASE 的校验和" >&2; exit 1; }
  if command -v sha256sum >/dev/null 2>&1; then
    ACTUAL=$(sha256sum "$PKG" | cut -d' ' -f1)
  elif command -v shasum >/dev/null 2>&1; then
    ACTUAL=$(shasum -a 256 "$PKG" | cut -d' ' -f1)
  else
    echo "错误：找不到 sha256sum / shasum，无法校验发行包" >&2
    exit 1
  fi
  if [ "$ACTUAL" != "$EXPECTED" ]; then
    echo "错误：发行包 sha256 不匹配" >&2
    echo "  文件: $PKG" >&2
    echo "  期望: $EXPECTED" >&2
    echo "  实际: $ACTUAL" >&2
    exit 1
  fi
  echo "sha256 校验通过：$BASE ($ACTUAL)"
fi

mkdir -p "$DIST"
TMP=$(mktemp -d "$DIST/verify.XXXXXX")
trap 'rm -rf "$TMP"' EXIT

echo "解包 $PKG → $TMP"
tar -xzf "$PKG" -C "$TMP"
PKG_DIR="$TMP/yanxin-$VERSION"
[ -d "$PKG_DIR" ] || {
  echo "缺少顶层目录 yanxin-$VERSION（期望 $PKG_DIR）" >&2
  echo "实际顶层目录：" >&2
  ls -1 "$TMP" >&2
  exit 1
}

echo "内容清单："
MISSING=0
for entry in bin/yanxin VERSION GIT_SHA systemd/yanxin.service \
  installer/install.sh installer/upgrade.sh installer/uninstall.sh; do
  if [ -e "$PKG_DIR/$entry" ]; then
    echo "  ok   $entry"
  else
    echo "  缺失 $entry" >&2
    MISSING=1
  fi
done
[ "$MISSING" = "0" ] || { echo "发行包内容不完整" >&2; exit 1; }
for entry in bin/yanxin installer/install.sh installer/upgrade.sh installer/uninstall.sh; do
  [ -x "$PKG_DIR/$entry" ] || { echo "$entry 不可执行" >&2; exit 1; }
done
PKG_VERSION=$(tr -d '[:space:]' < "$PKG_DIR/VERSION")
[ "$PKG_VERSION" = "$VERSION" ] || {
  echo "包内 VERSION（$PKG_VERSION）与仓库 VERSION（$VERSION）不一致" >&2
  exit 1
}
BIN="$PKG_DIR/bin/yanxin"

echo "版本检查："
VERSION_JSON=$("$BIN" version --json)
echo "$VERSION_JSON"
# 版本与 git sha 必须来自真实来源：不是硬编码的 dev / unknown。
case "$VERSION_JSON" in
  *"\"version\":\"$VERSION\""*) ;;
  *) echo "version --json 报的版本不是 $VERSION" >&2; exit 1 ;;
esac
case "$VERSION_JSON" in
  *'"git_sha":"unknown"'* | *'"git_sha":"dev"'* | *'"git_sha":""'*)
    echo "version --json 没读到真实 git sha（发行包缺 GIT_SHA？）" >&2
    exit 1
    ;;
esac
case "$VERSION_JSON" in
  *'"git_sha_source":"'"$PKG_DIR"'/GIT_SHA"'*) ;;
  *) echo "version --json 的 git sha 不是从包内 GIT_SHA 读的" >&2; exit 1 ;;
esac

echo "发布清单检查："
MANIFEST="$(dirname -- "$PKG")/release-manifest.json"
[ -f "$MANIFEST" ] || { echo "错误：缺少 release-manifest.json：$MANIFEST" >&2; exit 1; }
MANIFEST_JSON=$(cat "$MANIFEST")
echo "$MANIFEST_JSON"
MANIFEST_VERSION=$(printf '%s' "$MANIFEST_JSON" |
  sed -n 's/.*"version"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' | head -n 1)
[ "$MANIFEST_VERSION" = "$VERSION" ] || {
  echo "发布清单版本（$MANIFEST_VERSION）与 VERSION（$VERSION）不一致" >&2
  exit 1
}
MANIFEST_DOWNLOAD=$(printf '%s' "$MANIFEST_JSON" |
  sed -n 's/.*"download"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' | head -n 1)
[ -n "$MANIFEST_DOWNLOAD" ] || { echo "发布清单缺 download 字段" >&2; exit 1; }
MANIFEST_SHA=$(printf '%s' "$MANIFEST_JSON" |
  sed -n 's/.*"sha256"[[:space:]]*:[[:space:]]*"\([0-9a-fA-F]*\)".*/\1/p' | head -n 1)
[ -n "$MANIFEST_SHA" ] || { echo "发布清单缺 sha256 字段" >&2; exit 1; }
if command -v sha256sum >/dev/null 2>&1; then
  PKG_SHA=$(sha256sum "$PKG" | cut -d' ' -f1)
elif command -v shasum >/dev/null 2>&1; then
  PKG_SHA=$(shasum -a 256 "$PKG" | cut -d' ' -f1)
else
  echo "错误：找不到 sha256sum / shasum，无法核对发布清单" >&2
  exit 1
fi
[ "$PKG_SHA" = "$MANIFEST_SHA" ] || {
  echo "发布清单 sha256 与发行包不一致（清单 $MANIFEST_SHA，实际 $PKG_SHA）" >&2
  exit 1
}
echo "  download: $MANIFEST_DOWNLOAD"
echo "  sha256:   $MANIFEST_SHA"

echo "更新检查（离线清单，当前即清单版本，应无新版本）："
SAME_OUT=$("$BIN" version --check --manifest "$MANIFEST")
echo "$SAME_OUT"
case "$SAME_OUT" in
  *"已是最新版本"*) ;;
  *) echo "version --check 对本版本应报「已是最新版本」" >&2; exit 1 ;;
esac

NEXT_MANIFEST="$TMP/release-manifest-next.json"
cat > "$NEXT_MANIFEST" <<'NEXT'
{"channel":"stable","version":"99.0.0","download":"https://example.invalid/yanxin-linux-x64.tar.gz","sha256":"0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef"}
NEXT
NEXT_HUMAN=$("$BIN" version --check --manifest "$NEXT_MANIFEST")
echo "$NEXT_HUMAN"
case "$NEXT_HUMAN" in
  *"有新版本：99.0.0"*"下载地址：https://example.invalid/yanxin-linux-x64.tar.gz"*) ;;
  *) echo "version --check 没有按清单提示新版本与下载地址" >&2; exit 1 ;;
esac
NEXT_JSON=$("$BIN" version --check --json --manifest "$NEXT_MANIFEST")
echo "$NEXT_JSON"
case "$NEXT_JSON" in
  *'"update_available":true'*'"latest_version":"99.0.0"'*) ;;
  *) echo "version --check --json 的 update_available / latest_version 不对" >&2; exit 1 ;;
esac
case "$NEXT_JSON" in
  *'"download":"https://example.invalid/yanxin-linux-x64.tar.gz"'*'"sha256":"0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef"'*) ;;
  *) echo "version --check --json 没带上清单的 download / sha256" >&2; exit 1 ;;
esac

echo "初始化数据目录："
"$BIN" init --data-dir "$TMP/data"

echo "doctor："
DOCTOR_JSON=$("$BIN" doctor --data-dir "$TMP/data")
echo "$DOCTOR_JSON"
case "$DOCTOR_JSON" in
  *'"disk_free_bytes":'*) ;;
  *) echo "doctor 没报告磁盘余量（disk_free_bytes）" >&2; exit 1 ;;
esac
case "$DOCTOR_JSON" in
  *'"disk_ok":true'*) ;;
  *) echo "doctor 的磁盘余量检查未通过或没报告" >&2; exit 1 ;;
esac
echo "发行包校验通过"
