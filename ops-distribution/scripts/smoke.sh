#!/bin/sh
# 安装后冒烟：help / version / doctor（不启动常驻服务）。
set -eu
BIN="${1:-/opt/yanxin/current/bin/yanxin}"
"$BIN" --help > /dev/null
"$BIN" version --json
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
"$BIN" init --data-dir "$TMP/data" > /dev/null
"$BIN" doctor --data-dir "$TMP/data"
echo "smoke ok"
