#!/usr/bin/env bash
# 研心 native 测试入口：类型检查 + 单元测试 + 格式检查。
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
export PATH="${HOME}/.moon/bin:${PATH}"

if [[ -z "${MOON_CC:-}" && -x "${HOME}/toolchain/cc-wrapper.sh" ]]; then
  export MOON_CC="${HOME}/toolchain/cc-wrapper.sh"
fi

cd "${ROOT}"
moon check
moon test
moon fmt --check
