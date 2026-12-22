#!/bin/sh
# 清测试残留：moon test 会在 /tmp 留下大量临时库和目录（不自动清理）。
#
# 宿主机 /tmp 常常是 256M 的 tmpfs，跑几轮全量测试就会写满，
# 之后 `@storage.migrate` 失败、看起来像"随机挂测试"。跑测试前后各来一次。
#
# 只删 /tmp/yanxin-*：本项目测试用的临时前缀，不碰其它任何东西。
set -eu

TARGET=/tmp
PATTERN='yanxin-*'

COUNT=$(find "$TARGET" -maxdepth 1 -name "$PATTERN" 2>/dev/null | wc -l | tr -d ' ')
if [ "$COUNT" -eq 0 ]; then
  echo "没有测试残留（$TARGET/$PATTERN）"
  exit 0
fi

SIZE=$(du -sh --total $(find "$TARGET" -maxdepth 1 -name "$PATTERN" 2>/dev/null) 2>/dev/null \
  | tail -n 1 | cut -f1)
echo "清理 $COUNT 项测试残留（约 ${SIZE:-0}）：$TARGET/$PATTERN"

# 逐个删；min 与 find 的 -delete 在部分文件系统上对目录不递归，用 rm -rf。
find "$TARGET" -maxdepth 1 -name "$PATTERN" -exec rm -rf {} + 2>/dev/null || true

LEFT=$(find "$TARGET" -maxdepth 1 -name "$PATTERN" 2>/dev/null | wc -l | tr -d ' ')
echo "剩余 $LEFT 项"
df -h "$TARGET" | tail -n 1