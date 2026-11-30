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

VERSION=$(tar -xOzf "$PACKAGE" VERSION 2>/dev/null || echo "unknown")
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
tar -xzf "$PACKAGE" -C "$TARGET"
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
