#!/usr/bin/env bash
# 研心构建/测试前的磁盘预检。
#
# 背景：本机项目位于 8.8G 的 /data 分区，`_build` 单次构建会涨到 400M+。
# 历史上曾因 ENOSPC 导致 native 链接失败（crt1.o / libc.so.6 找不到）。
# 此脚本在构建前给出预警，避免跑到一半才失败。
#
# 用法：
#   ./scripts/check-disk.sh            # 预警模式（默认）：不足时打印警告，不阻断
#   ./scripts/check-disk.sh --strict   # 严格模式：不足时以非零码退出（CI 用）
#
# 可用环境变量覆盖阈值（单位 GB）：
#   YANXIN_DISK_WARN_GB  默认 2
#   YANXIN_DISK_FAIL_GB  默认 1
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
WARN_GB="${YANXIN_DISK_WARN_GB:-2}"
FAIL_GB="${YANXIN_DISK_FAIL_GB:-1}"

STRICT=0
if [[ "${1:-}" == "--strict" ]]; then
  STRICT=1
fi

# 取项目所在分区的可用空间（KB）
avail_kb="$(df -Pk "${ROOT}" | awk 'NR==2 {print $4}')"
avail_gb=$((avail_kb / 1024 / 1024))
mount_point="$(df -Pk "${ROOT}" | awk 'NR==2 {print $6}')"
used_pct="$(df -Pk "${ROOT}" | awk 'NR==2 {print $5}')"

if ((avail_gb < FAIL_GB)); then
  echo "❌ 磁盘严重不足：${mount_point} 仅剩 ${avail_gb}G（阈值 ${FAIL_GB}G）" >&2
  echo "   先清理再构建，例如：" >&2
  echo "     rm -rf ${ROOT}/_build" >&2
  echo "     pnpm store prune" >&2
  echo "     journalctl --vacuum-size=50M   # 宿主机" >&2
  if ((STRICT)); then
    exit 1
  fi
elif ((avail_gb < WARN_GB)); then
  echo "⚠️  磁盘偏紧：${mount_point} 剩 ${avail_gb}G（已用 ${used_pct}）" >&2
  echo "   大白话：构建可能中途 ENOSPC。清理选项：" >&2
  echo "     rm -rf ${ROOT}/_build              # 可重建，约 400M" >&2
  echo "     pnpm store prune                   # pnpm 缓存" >&2
  echo "     du -sh ~/.cache/* | sort -rh       # 看谁在吃盘" >&2
else
  echo "✅ 磁盘充足：${mount_point} 剩 ${avail_gb}G（已用 ${used_pct}）"
fi

# 附带报告 _build 体积，便于判断是否值得清
if [[ -d "${ROOT}/_build" ]]; then
  build_size="$(du -sh "${ROOT}/_build" 2>/dev/null | awk '{print $1}')"
  echo "   _build 当前占用：${build_size:-未知}"
fi
