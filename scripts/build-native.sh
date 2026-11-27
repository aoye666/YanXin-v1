#!/usr/bin/env bash
# 研心 native 构建入口。
#
# 为什么需要这个脚本：
#   - MoonBit 工具链在 ~/.moon/bin，非登录 shell 往往不在 PATH；
#   - 本机 native 编译需要 C 编译器，仓库保留 MOON_CC 覆盖点。
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
export PATH="${HOME}/.moon/bin:${PATH}"

if [[ -z "${MOON_CC:-}" && -x "${HOME}/toolchain/cc-wrapper.sh" ]]; then
  export MOON_CC="${HOME}/toolchain/cc-wrapper.sh"
fi

cd "${ROOT}"
moon build --target native --release "$@"
