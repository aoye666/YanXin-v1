#!/bin/sh
# 研心安装脚本：解压到 PREFIX/<version>，切换 current，注册 systemd，初始化数据目录。
set -eu

PREFIX="${PREFIX:-/opt/yanxin}"
DATA_DIR="${DATA_DIR:-/var/lib/yanxin}"
SERVICE_NAME="yanxin"
DRY_RUN=0
ROOT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)

usage() {
  echo "用法: install.sh [--dry-run] [--prefix <dir>] [--data-dir <dir>]"
}

while [ "$#" -gt 0 ]; do
  case "$1" in
    --dry-run) DRY_RUN=1 ;;
    --prefix) PREFIX="$2"; shift ;;
    --data-dir) DATA_DIR="$2"; shift ;;
    -h|--help) usage; exit 0 ;;
    *) echo "未知参数: $1"; usage; exit 2 ;;
  esac
  shift
done

# VERSION 可能带 CRLF / 行尾空白；去掉所有空白，否则安装目录会变成 "<ver>\r"。
# 先判存在再读，避免 shell 自己往 stderr 打 "cannot open ..."。
VERSION=""
if [ -r "$ROOT_DIR/VERSION" ]; then
  VERSION=$(tr -d '[:space:]' < "$ROOT_DIR/VERSION" || true)
fi
[ -n "$VERSION" ] || VERSION="0.1.0"
TARGET="$PREFIX/$VERSION"

echo "研心安装计划"
echo "  版本:      $VERSION"
echo "  安装目录:  $TARGET"
echo "  数据目录:  $DATA_DIR"
echo "  systemd:   /etc/systemd/system/$SERVICE_NAME.service"

if [ "$DRY_RUN" = "1" ]; then
  echo "[dry-run] 1) 解压 $ROOT_DIR 到 $TARGET"
  echo "[dry-run] 2) 切换 symlink $PREFIX/current -> $TARGET"
  echo "[dry-run] 3) 安装 systemd unit 并 daemon-reload / enable --now"
  echo "[dry-run] 4) yanxin init --data-dir $DATA_DIR"
  echo "[dry-run] 5) yanxin doctor --data-dir $DATA_DIR"
  exit 0
fi

if [ "$(id -u)" != "0" ]; then
  echo "需要 root 权限（或使用 --dry-run 查看计划）" >&2
  exit 1
fi

mkdir -p "$TARGET"
cp -R "$ROOT_DIR/." "$TARGET/"
ln -sfn "$TARGET" "$PREFIX/current"
install -m 0644 "$ROOT_DIR/systemd/$SERVICE_NAME.service" "/etc/systemd/system/$SERVICE_NAME.service"
systemctl daemon-reload
systemctl enable --now "$SERVICE_NAME"
"$PREFIX/current/bin/yanxin" init --data-dir "$DATA_DIR"
"$PREFIX/current/bin/yanxin" doctor --data-dir "$DATA_DIR"
echo "安装完成：$PREFIX/current"
