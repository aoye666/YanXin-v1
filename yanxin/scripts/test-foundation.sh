#!/usr/bin/env bash
# foundation 测试入口（spec 的 scripts/test-foundation.sh）。
#
# 覆盖：
#   - 各 foundation 包的包内单测（MoonBit 惯例：`*_test.mbt` 与源码同目录）
#   - tests/unit：跨包纯逻辑单测
#   - tests/integration：真实 UDS / 文件系统集成测试
#
# 用法：
#   scripts/test-foundation.sh [--target-dir <dir>]
#   YANXIN_TARGET_DIR=/some/dir scripts/test-foundation.sh
set -euo pipefail

ROOT="$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)"
cd "$ROOT"

TARGET_DIR="${YANXIN_TARGET_DIR:-$ROOT/_build}"

while [ $# -gt 0 ]; do
  case "$1" in
    --target-dir)
      if [ $# -lt 2 ]; then
        echo "--target-dir 需要一个目录参数" >&2
        exit 2
      fi
      TARGET_DIR="$2"
      shift 2
      ;;
    -h|--help)
      echo "用法: $0 [--target-dir <dir>]"
      echo "环境变量 YANXIN_TARGET_DIR 也可指定构建目录（默认 <module>/_build）"
      exit 0
      ;;
    *)
      echo "未知参数：$1" >&2
      exit 2
      ;;
  esac
done

if [ -x "$HOME/.moon/bin/moon" ]; then
  export PATH="$HOME/.moon/bin:$PATH"
fi
# 本机没有系统 cc 时，允许用工具链里的 cc 包装器（可通过 MOON_CC 显式覆盖）。
if [ -z "${MOON_CC:-}" ] && [ -x "$HOME/toolchain/cc-wrapper.sh" ]; then
  export MOON_CC="$HOME/toolchain/cc-wrapper.sh"
fi
if ! command -v moon >/dev/null 2>&1; then
  echo "找不到 moon 命令；请先安装 MoonBit 工具链（PATH 含 ~/.moon/bin）" >&2
  exit 127
fi

PKGS=(
  foundation/audit
  foundation/config
  foundation/ipc
  foundation/log
  foundation/platform
  foundation/process
  foundation/secrets
  foundation/storage
  tests/unit
  tests/integration
)

for pkg in "${PKGS[@]}"; do
  if [ ! -d "$pkg" ]; then
    echo "跳过不存在的包目录：$pkg" >&2
    continue
  fi
  echo "==> moon test $pkg"
  moon test "$pkg" --target-dir "$TARGET_DIR"
done

echo "foundation 测试全部通过（target-dir=$TARGET_DIR）"
