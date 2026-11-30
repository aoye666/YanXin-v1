#!/bin/sh
# 研心卸载脚本：停服务、移除 unit；默认保留数据目录。
set -eu

PREFIX="${PREFIX:-/opt/yanxin}"
DATA_DIR="${DATA_DIR:-/var/lib/yanxin}"
SERVICE_NAME="yanxin"
PURGE_DATA=0

while [ "$#" -gt 0 ]; do
  case "$1" in
    --purge-data) PURGE_DATA=1 ;;
    *) echo "未知参数: $1"; exit 2 ;;
  esac
  shift
done

if [ "$(id -u)" != "0" ]; then
  echo "需要 root 权限" >&2
  exit 1
fi

systemctl stop "$SERVICE_NAME" 2>/dev/null || true
systemctl disable "$SERVICE_NAME" 2>/dev/null || true
rm -f "/etc/systemd/system/$SERVICE_NAME.service"
systemctl daemon-reload
if [ "$PURGE_DATA" = "1" ]; then
  echo "删除数据目录：$DATA_DIR"
  rm -rf "$DATA_DIR"
else
  echo "保留数据目录：$DATA_DIR（如需删除用 --purge-data）"
fi
echo "二进制保留在 $PREFIX（手动删除：rm -rf $PREFIX）"
