#!/bin/sh
# 研心升级脚本：备份 → 停服务 → 切换版本 → 启动 → doctor；失败自动回滚。
set -eu

PREFIX="${PREFIX:-/opt/yanxin}"
DATA_DIR="${DATA_DIR:-/var/lib/yanxin}"
SERVICE_NAME="yanxin"
PACKAGE=""

while [ "$#" -gt 0 ]; do
  case "$1" in
    --package) PACKAGE="$2"; shift ;;
    *) echo "未知参数: $1"; exit 2 ;;
  esac
  shift
done

if [ -z "$PACKAGE" ] || [ ! -f "$PACKAGE" ]; then
  echo "用法: upgrade.sh --package <yanxin-linux-x64.tar.gz>" >&2
  exit 2
fi
if [ "$(id -u)" != "0" ]; then
  echo "需要 root 权限" >&2
  exit 1
fi

# tar 内 VERSION 的真实路径是 <包名>/VERSION（包名形如 yanxin-0.1.0），
# 直接从 tar 根取 VERSION 永远取不到。先取顶层目录名作前缀，再取 <prefix>/VERSION。
PKG_TOP=$(tar -tzf "$PACKAGE" 2>/dev/null | head -n 1 | cut -d/ -f1)
if [ -z "$PKG_TOP" ]; then
  echo "错误：无法读取包内顶层目录（$PACKAGE 可能不是有效 tar.gz）" >&2
  exit 1
fi
VERSION=$(tar -xOzf "$PACKAGE" "$PKG_TOP/VERSION" 2>/dev/null | tr -d '[:space:]' || true)
if [ -z "$VERSION" ]; then
  echo "错误：包里缺少 $PKG_TOP/VERSION，拒绝升级（不再 fallback 成 unknown）" >&2
  exit 1
fi
TARGET="$PREFIX/$VERSION"
BACKUP_DIR="$DATA_DIR/backups"
mkdir -p "$BACKUP_DIR"
STAMP=$(date -u +%Y%m%dT%H%M%SZ)

echo "1/6 备份数据目录..."
"$PREFIX/current/bin/yanxin" backup --data-dir "$DATA_DIR" --out "$BACKUP_DIR/upgrade-$STAMP" || {
  echo "备份失败，终止升级" >&2; exit 1;
}
PREVIOUS=$(readlink -f "$PREFIX/current" || true)

echo "2/6 停服务..."
systemctl stop "$SERVICE_NAME"

echo "3/6 解压新版本到 $TARGET..."
mkdir -p "$TARGET"
# 包内是一层 yanxin-<ver>/ 目录，必须 strip 掉，否则二进制落在
# $TARGET/yanxin-<ver>/bin/yanxin，而 $PREFIX/current/bin/yanxin 不存在 → 升级必回滚。
tar -xzf "$PACKAGE" -C "$TARGET" --strip-components=1
[ -x "$TARGET/bin/yanxin" ] || {
  echo "错误：解包后缺少 $TARGET/bin/yanxin，回滚..." >&2
  ln -sfn "$PREVIOUS" "$PREFIX/current"
  systemctl start "$SERVICE_NAME" || true
  exit 1
}
ln -sfn "$TARGET" "$PREFIX/current"

echo "4/6 启动服务..."
if ! systemctl start "$SERVICE_NAME"; then
  echo "启动失败，回滚..." >&2
  ln -sfn "$PREVIOUS" "$PREFIX/current"
  systemctl start "$SERVICE_NAME" || true
  exit 1
fi

echo "5/6 doctor 检查..."
if ! "$PREFIX/current/bin/yanxin" doctor --data-dir "$DATA_DIR"; then
  echo "doctor 失败，回滚..." >&2
  systemctl stop "$SERVICE_NAME"
  ln -sfn "$PREVIOUS" "$PREFIX/current"
  systemctl start "$SERVICE_NAME" || true
  exit 1
fi
echo "6/6 升级完成：$VERSION（备份 $BACKUP_DIR/upgrade-$STAMP）"
