#!/bin/sh
# 假插件启动入口：定位 python3 后 exec 到 fake_plugin.py。
set -eu
DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
if [ -n "${YANXIN_PYTHON:-}" ] && [ -x "$YANXIN_PYTHON" ]; then
  PY="$YANXIN_PYTHON"
elif command -v python3 >/dev/null 2>&1; then
  PY=$(command -v python3)
elif [ -x "$HOME/.local/bin/python3" ]; then
  PY="$HOME/.local/bin/python3"
elif [ -x "/data/dsh/home/.local/bin/python3" ]; then
  PY="/data/dsh/home/.local/bin/python3"
else
  echo "fake_plugin: python3 not found" >&2
  exit 127
fi
exec "$PY" "$DIR/fake_plugin.py" "$@"
