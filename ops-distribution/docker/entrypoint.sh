#!/bin/sh
# 容器入口：确保数据目录存在后交给 yanxin。
set -eu
DATA_DIR="${YANXIN_DATA_DIR:-/var/lib/yanxin}"
mkdir -p "$DATA_DIR"
exec /usr/local/bin/yanxin "$@"
