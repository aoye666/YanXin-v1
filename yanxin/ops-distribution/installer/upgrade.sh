#!/bin/sh
# 研心升级脚本：校验 → 停服务 → 备份 → 切版本 → 启动 → doctor；失败自动回滚 symlink 并恢复备份数据。
set -eu

PREFIX="${PREFIX:-/opt/yanxin}"
DATA_DIR="${DATA_DIR:-/var/lib/yanxin}"
SERVICE_NAME="yanxin"
PACKAGE=""
SHA256SUMS_FILE=""
SKIP_CHECKSUM=0
DATA_TOUCHED=0
BACKUP_DIR=""

usage() {
  echo "用法: upgrade.sh --package <yanxin-linux-x64.tar.gz> [--sha256sums <SHA256SUMS>] [--skip-checksum]"
}

# 计算文件的 sha256；依次尝试 sha256sum / shasum / openssl，都没有就失败（不静默跳过）。
sha256_of() {
  if command -v sha256sum >/dev/null 2>&1; then
    sha256sum "$1" | cut -d' ' -f1
  elif command -v shasum >/dev/null 2>&1; then
    shasum -a 256 "$1" | cut -d' ' -f1
  elif command -v openssl >/dev/null 2>&1; then
    openssl dgst -sha256 "$1" | awk '{print $NF}'
  else
    echo "错误：找不到 sha256sum / shasum / openssl，无法校验安装包" >&2
    return 1
  fi
}

# 从 SHA256SUMS 里取某个文件名的期望 sha256（兼容 "<sha>  file"、制表符、"<sha> *file" 与带路径的写法）。
expected_sha256() {
  while read -r sum file; do
    case "$sum" in
      '#'*) continue ;;
    esac
    file=${file#\*}
    file=${file##*/}
    if [ "$file" = "$2" ]; then
      printf '%s\n' "$sum"
      return 0
    fi
  done < "$1"
  return 1
}

verify_package() {
  pkg="$1"
  sums="$2"
  [ -f "$sums" ] || { echo "错误：缺少 SHA256SUMS：$sums" >&2; return 1; }
  base=$(basename -- "$pkg")
  expected=$(expected_sha256 "$sums" "$base") || {
    echo "错误：$sums 里没有 $base 的校验和" >&2
    return 1
  }
  actual=$(sha256_of "$pkg") || return 1
  if [ "$actual" != "$expected" ]; then
    echo "错误：安装包 sha256 不匹配，拒绝升级" >&2
    echo "  文件: $pkg" >&2
    echo "  期望: $expected" >&2
    echo "  实际: $actual" >&2
    return 1
  fi
  echo "sha256 校验通过：$base ($actual)"
}

# 从备份恢复数据目录。
#
# 不是"覆盖"：把失败现场整体挪到 ${DATA_DIR}.failed-<时间戳>，再从备份重建数据目录，
# 这样升级过程中新增的文件不会残留。失败现场不删，留给人工排查。
restore_backup() {
  [ -n "$BACKUP_DIR" ] && [ -d "$BACKUP_DIR" ] || {
    echo "错误：找不到备份 $BACKUP_DIR，无法恢复数据" >&2
    return 1
  }
  FAILED_DIR="${DATA_DIR}.failed-$STAMP"
  suffix=1
  while [ -e "$FAILED_DIR" ]; do
    FAILED_DIR="${DATA_DIR}.failed-$STAMP-$suffix"
    suffix=$((suffix + 1))
  done
  if mv "$DATA_DIR" "$FAILED_DIR" 2>/dev/null; then
    # 备份目录跟着数据目录一起被挪走了；先移回新数据目录，再从它恢复。
    mkdir -p "$DATA_DIR/backups"
    mv "$FAILED_DIR/backups/$(basename -- "$BACKUP_DIR")" "$BACKUP_DIR" || {
      echo "错误：挪不回备份目录（$FAILED_DIR/backups/$(basename -- "$BACKUP_DIR")）" >&2
      return 1
    }
    if "$PREFIX/current/bin/yanxin" restore --data-dir "$DATA_DIR" --from "$BACKUP_DIR"; then
      echo "数据已从备份恢复：$BACKUP_DIR（失败现场保留在 $FAILED_DIR）"
    else
      echo "错误：从备份恢复失败；失败现场 $FAILED_DIR，备份 $BACKUP_DIR" >&2
      return 1
    fi
  else
    # 数据目录可能是挂载点（mv 会 EBUSY）；退化成就地恢复。
    echo "警告：挪不开数据目录（可能是挂载点），改为就地恢复" >&2
    "$PREFIX/current/bin/yanxin" restore --data-dir "$DATA_DIR" --from "$BACKUP_DIR"
  fi
}

# 回滚：停服务 → 切回上一版 symlink →（新版本跑过就）恢复备份数据 → 启动旧版。
rollback() {
  echo "回滚：$1" >&2
  systemctl stop "$SERVICE_NAME" || true
  if [ -n "$PREVIOUS" ] && [ -d "$PREVIOUS" ]; then
    ln -sfn "$PREVIOUS" "$PREFIX/current"
  else
    echo "警告：读不到上一版目录（$PREVIOUS），symlink 未切回" >&2
  fi
  if [ "$DATA_TOUCHED" = "1" ]; then
    restore_backup || echo "警告：数据恢复失败，见上方日志" >&2
  else
    echo "新版本没有启动过，数据目录未改动，无需恢复"
  fi
  systemctl start "$SERVICE_NAME" || echo "警告：回滚后启动服务失败" >&2
}

while [ "$#" -gt 0 ]; do
  case "$1" in
    --package) PACKAGE="$2"; shift ;;
    --sha256sums) SHA256SUMS_FILE="$2"; shift ;;
    --skip-checksum) SKIP_CHECKSUM=1 ;;
    -h|--help) usage; exit 0 ;;
    *) echo "未知参数: $1"; usage; exit 2 ;;
  esac
  shift
done

if [ -z "$PACKAGE" ] || [ ! -f "$PACKAGE" ]; then
  usage >&2
  exit 2
fi
if [ "$(id -u)" != "0" ]; then
  echo "需要 root 权限" >&2
  exit 1
fi
if [ -z "$SHA256SUMS_FILE" ]; then
  SHA256SUMS_FILE="$(dirname -- "$PACKAGE")/SHA256SUMS"
fi

echo "1/6 校验安装包..."
if [ "$SKIP_CHECKSUM" = "1" ]; then
  echo "警告：已按 --skip-checksum 跳过安装包 sha256 校验" >&2
else
  verify_package "$PACKAGE" "$SHA256SUMS_FILE"
fi

# tar 内 VERSION 的真实路径是 <包名>/VERSION（包名形如 yanxin-0.1.0），
# 直接从 tar 根取 VERSION 永远取不到。先取顶层目录名作前缀，再取 <prefix>/VERSION。
PKG_TOP=$(tar -tzf "$PACKAGE" 2>/dev/null | head -n 1 | cut -d/ -f1)
if [ -z "$PKG_TOP" ]; then
  echo "错误：无法读取包内顶层目录（$PACKAGE 可能不是有效 tar.gz）" >&2
  exit 1
fi
VERSION=$(tar -xOzf "$PACKAGE" "$PKG_TOP/VERSION" 2>/dev/null | tr -d '[:space:]' || true)
if [ -z "$VERSION" ]; then
  echo "错误：包里缺少 $PKG_TOP/VERSION，拒绝升级（不再 fallback 成 unknown）" >&2
  exit 1
fi
TARGET="$PREFIX/$VERSION"
CURRENT_BIN="$PREFIX/current/bin/yanxin"
[ -x "$CURRENT_BIN" ] || {
  echo "错误：没装当前版本（$CURRENT_BIN 不存在），首次安装请用 install.sh" >&2
  exit 1
}
PREVIOUS=$(readlink -f "$PREFIX/current" || true)
STAMP=$(date -u +%Y%m%dT%H%M%SZ)

echo "2/6 停服务并备份数据目录..."
# 先停服务再备份：服务在跑时直接拷 SQLite 文件可能拿到写了一半的页，
# 这种备份回滚回去比不备份更糟。
systemctl stop "$SERVICE_NAME"
BACKUP_DIR="$DATA_DIR/backups/upgrade-$STAMP"
suffix=1
while [ -e "$BACKUP_DIR" ]; do
  # 同一秒内重复升级时不往旧备份目录里合并。
  BACKUP_DIR="$DATA_DIR/backups/upgrade-$STAMP-$suffix"
  suffix=$((suffix + 1))
done
mkdir -p "$DATA_DIR/backups"
"$CURRENT_BIN" backup --data-dir "$DATA_DIR" --out "$BACKUP_DIR" || {
  echo "备份失败，终止升级（数据未改动）" >&2
  systemctl start "$SERVICE_NAME" || true
  exit 1
}

echo "3/6 解压新版本到 $TARGET..."
mkdir -p "$TARGET"
# 包内是一层 yanxin-<ver>/ 目录，必须 strip 掉，否则二进制落在
# $TARGET/yanxin-<ver>/bin/yanxin，而 $PREFIX/current/bin/yanxin 不存在 → 升级必回滚。
tar -xzf "$PACKAGE" -C "$TARGET" --strip-components=1
if [ ! -x "$TARGET/bin/yanxin" ]; then
  echo "错误：解包后缺少 $TARGET/bin/yanxin" >&2
  rollback "解包不完整"
  exit 1
fi
ln -sfn "$TARGET" "$PREFIX/current"

echo "4/6 启动服务..."
# 从这里起新版本可能写过数据目录（迁移、doctor 的写入探测），失败时必须连数据一起恢复。
DATA_TOUCHED=1
if ! systemctl start "$SERVICE_NAME"; then
  rollback "启动失败"
  exit 1
fi

echo "5/6 doctor 检查..."
if ! "$PREFIX/current/bin/yanxin" doctor --data-dir "$DATA_DIR"; then
  rollback "doctor 失败"
  exit 1
fi
echo "6/6 升级完成：$VERSION（备份 $BACKUP_DIR）"
