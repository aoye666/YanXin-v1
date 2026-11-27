#!/usr/bin/env bash
# foundation soak：反复 init/doctor/backup/restore，观察文件句柄与内存是否增长。
# 用法：./scripts/soak-foundation.sh [轮数] [间隔秒]
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
BIN="${ROOT}/_build/native/release/build/cmd/yanxin/yanxin.exe"
ROUNDS="${1:-60}"
SLEEP="${2:-1}"

if [[ ! -x "${BIN}" ]]; then
  echo "缺少 native 产物：先跑 ./scripts/build-native.sh" >&2
  exit 1
fi

DATA="$(mktemp -d /tmp/yanxin-soak.XXXXXX)"
trap 'rm -rf "${DATA}" "${DATA}-r"' EXIT

"${BIN}" init --data-dir "${DATA}" > /dev/null

for i in $(seq 1 "${ROUNDS}"); do
  "${BIN}" doctor --data-dir "${DATA}" > /dev/null
  rm -rf "${DATA}-r"
  "${BIN}" backup --data-dir "${DATA}" --out "${DATA}/b" > /dev/null
  "${BIN}" restore --data-dir "${DATA}-r" --from "${DATA}/b" > /dev/null
  rm -rf "${DATA}/b"
  if (( i % 10 == 0 )); then
    fds=$(ls /proc/$$/fd 2>/dev/null | wc -l)
    rss=$(awk '/VmRSS/ {print $2}' /proc/$$/status 2>/dev/null || echo "?")
    echo "round=${i} shell_fds=${fds} shell_rss_kb=${rss}"
  fi
  sleep "${SLEEP}"
done

echo "soak 完成：${ROUNDS} 轮"
