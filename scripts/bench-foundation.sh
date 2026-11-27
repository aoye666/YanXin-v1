#!/usr/bin/env bash
# foundation 基准：冷启动、IPC 往返、SQLite 查询、日志写入。
# 输出直接写 tests/bench/README.md 的表格行，便于人工比对趋势。
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
BIN="${ROOT}/_build/native/release/build/cmd/yanxin/yanxin.exe"
DATA="$(mktemp -d /tmp/yanxin-bench.XXXXXX)"

if [[ ! -x "${BIN}" ]]; then
  echo "缺少 native 产物：先跑 ./scripts/build-native.sh" >&2
  exit 1
fi

echo "## foundation 基准（$(date -u +%Y-%m-%dT%H:%M:%SZ)）"
echo

echo "### 冷启动"
START=$(date +%s%N)
"${BIN}" init --data-dir "${DATA}" > /dev/null
END=$(date +%s%N)
echo "- yanxin init（含建库）：$(( (END - START) / 1000000 )) ms"

echo
echo "### doctor"
for i in 1 2 3 4 5; do
  S=$(date +%s%N)
  "${BIN}" doctor --data-dir "${DATA}" > /dev/null
  E=$(date +%s%N)
  echo "- doctor #${i}: $(( (E - S) / 1000000 )) ms"
done

echo
echo "### 备份/恢复"
S=$(date +%s%N)
"${BIN}" backup --data-dir "${DATA}" --out "${DATA}/bench-backup" > /dev/null
E=$(date +%s%N)
echo "- backup: $(( (E - S) / 1000000 )) ms"
S=$(date +%s%N)
"${BIN}" restore --data-dir "${DATA}-restored" --from "${DATA}/bench-backup" > /dev/null
E=$(date +%s%N)
echo "- restore: $(( (E - S) / 1000000 )) ms"

rm -rf "${DATA}" "${DATA}-restored"
