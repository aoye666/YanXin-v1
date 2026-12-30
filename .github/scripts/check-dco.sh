#!/usr/bin/env bash
# 检查提交范围内每个非合并提交是否带与作者邮箱一致的 DCO 签署。
# 用法：.github/scripts/check-dco.sh <base> <head>
set -euo pipefail

base="${1:?缺少 base 提交}"
head="${2:?缺少 head 提交}"

fail=0
checked=0

while IFS= read -r commit; do
  [ -n "$commit" ] || continue
  checked=$((checked + 1))

  author_email="$(git log -1 --format='%ae' "$commit")"
  subject="$(git log -1 --format='%s' "$commit")"
  message="$(git log -1 --format='%B' "$commit")"

  signed=0
  while IFS= read -r line; do
    if printf '%s\n' "$line" | grep -Eq '^Signed-off-by: .+ <[^<>]+>$'; then
      email="$(printf '%s\n' "$line" | sed -E 's/^Signed-off-by: .*<([^<>]+)>$/\1/')"
      if [ "$(printf '%s' "$email" | tr '[:upper:]' '[:lower:]')" = "$(printf '%s' "$author_email" | tr '[:upper:]' '[:lower:]')" ]; then
        signed=1
        break
      fi
    fi
  done <<< "$message"

  if [ "$signed" -ne 1 ]; then
    short="$(git rev-parse --short "$commit")"
    echo "::error::commit ${short} (${subject}) 缺少与作者 ${author_email} 一致的 Signed-off-by" >&2
    fail=1
  fi
done < <(git rev-list --no-merges "${base}..${head}")

if [ "$fail" -eq 0 ]; then
  echo "DCO 检查通过：${checked} 个非合并提交均带 Signed-off-by。"
fi
exit "$fail"
