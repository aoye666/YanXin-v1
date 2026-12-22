#!/bin/sh
# 研心安装脚本：校验安装包 → 解压到 PREFIX/<version> → 切换 current → 注册 systemd → 初始化数据目录。
set -eu

PREFIX="${PREFIX:-/opt/yanxin}"
DATA_DIR="${DATA_DIR:-/var/lib/yanxin}"
SERVICE_NAME="yanxin"
# systemd unit 的安装目录；非标准布局（如 /usr/lib/systemd/system）可覆盖。
SYSTEMD_UNIT_DIR="${SYSTEMD_UNIT_DIR:-/etc/systemd/system}"
# systemd 运行时目录：系统以 systemd 启动时才有 /run/systemd/system。
# 容器里常装了 systemctl 但不在 systemd 下运行，所以两个条件都要满足。
SYSTEMD_RUNTIME_DIR="${SYSTEMD_RUNTIME_DIR:-/run/systemd/system}"
DRY_RUN=0
PACKAGE=""
SHA256SUMS_FILE=""
SKIP_CHECKSUM=0
ROOT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)

usage() {
  echo "用法: install.sh [--dry-run] [--prefix <dir>] [--data-dir <dir>]"
  echo "                 [--package <yanxin-linux-x64.tar.gz>] [--sha256sums <SHA256SUMS>]"
  echo "                 [--skip-checksum]"
  echo ""
  echo "  --package       安装包路径；不给时自动找解包目录旁边的 yanxin-linux-x64.tar.gz"
  echo "  --sha256sums    校验和文件；不给时取安装包同目录的 SHA256SUMS"
  echo "  --skip-checksum 跳过 sha256 校验（只在来源已确认可信时用）"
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
    echo "错误：安装包 sha256 不匹配，拒绝安装" >&2
    echo "  文件: $pkg" >&2
    echo "  期望: $expected" >&2
    echo "  实际: $actual" >&2
    return 1
  fi
  echo "sha256 校验通过：$base ($actual)"
}

# systemd 可用性：systemctl 在 PATH 里，且系统确实由 systemd 启动。
systemd_available() {
  command -v systemctl >/dev/null 2>&1 || return 1
  [ -d "$SYSTEMD_RUNTIME_DIR" ]
}

# 目录（或将被创建的目标目录）是否可写：目录不存在时向上找最近的已存在祖先。
# 这样 dry-run / 实跑都能在动系统之前把权限问题报出来，且不创建任何目录。
dir_writable() {
  dir="$1"
  if [ -e "$dir" ] && [ ! -d "$dir" ]; then
    return 1
  fi
  while [ ! -e "$dir" ]; do
    parent=$(dirname -- "$dir")
    [ "$parent" = "$dir" ] && return 1
    dir="$parent"
  done
  [ -d "$dir" ] && [ -w "$dir" ]
}

# 包内 VERSION 的真实路径是 <顶层目录>/VERSION（顶层目录形如 yanxin-0.1.0）。
package_version() {
  top=$(tar -tzf "$1" 2>/dev/null | head -n 1 | cut -d/ -f1)
  [ -n "$top" ] || return 1
  tar -xOzf "$1" "$top/VERSION" 2>/dev/null | tr -d '[:space:]'
}

while [ "$#" -gt 0 ]; do
  case "$1" in
    --dry-run) DRY_RUN=1 ;;
    --prefix) PREFIX="$2"; shift ;;
    --data-dir) DATA_DIR="$2"; shift ;;
    --package) PACKAGE="$2"; shift ;;
    --sha256sums) SHA256SUMS_FILE="$2"; shift ;;
    --skip-checksum) SKIP_CHECKSUM=1 ;;
    -h|--help) usage; exit 0 ;;
    *) echo "未知参数: $1"; usage; exit 2 ;;
  esac
  shift
done

# 没显式给 --package 时，找解包目录旁边的发行包（下载目录里通常两者并排）。
if [ -z "$PACKAGE" ] && [ -f "$ROOT_DIR/../yanxin-linux-x64.tar.gz" ]; then
  PACKAGE="$ROOT_DIR/../yanxin-linux-x64.tar.gz"
fi
if [ -n "$PACKAGE" ] && [ ! -f "$PACKAGE" ]; then
  echo "错误：安装包不存在：$PACKAGE" >&2
  exit 1
fi
if [ -n "$PACKAGE" ] && [ -z "$SHA256SUMS_FILE" ]; then
  SHA256SUMS_FILE="$(dirname -- "$PACKAGE")/SHA256SUMS"
fi

# 版本号：有安装包就从包里读，否则读解包目录的 VERSION。
# 两者都可能带 CRLF / 行尾空白；去掉所有空白，否则安装目录会变成 "<ver>\r"。
VERSION=""
if [ -n "$PACKAGE" ]; then
  VERSION=$(package_version "$PACKAGE" || true)
  [ -n "$VERSION" ] || {
    echo "错误：包里读不到 VERSION（$PACKAGE 不是有效发行包）" >&2
    exit 1
  }
else
  if [ -r "$ROOT_DIR/VERSION" ]; then
    VERSION=$(tr -d '[:space:]' < "$ROOT_DIR/VERSION" || true)
  fi
  [ -n "$VERSION" ] || { echo "错误：读不到 VERSION（$ROOT_DIR/VERSION）" >&2; exit 1; }
fi
TARGET="$PREFIX/$VERSION"

# 动系统前的只读检查：systemd 可用性 + 目标目录可写。
# 这些检查不创建任何目录，dry-run 也能跑。
SYSTEMD_OK=0
systemd_available && SYSTEMD_OK=1
DIR_CHECK_FAILED=0
check_dir() {
  if ! dir_writable "$2"; then
    echo "  目标检查失败：$1 不可写或不是目录：$2" >&2
    DIR_CHECK_FAILED=1
  fi
}
check_dir "安装前缀" "$PREFIX"
check_dir "数据目录" "$DATA_DIR"
check_dir "systemd unit 目录" "$SYSTEMD_UNIT_DIR"
if [ -e "$TARGET" ] && [ ! -d "$TARGET" ]; then
  echo "  目标检查失败：$TARGET 已存在但不是目录" >&2
  DIR_CHECK_FAILED=1
fi

echo "研心安装计划"
echo "  版本:      $VERSION"
if [ -n "$PACKAGE" ]; then
  if [ "$SKIP_CHECKSUM" = "1" ]; then
    echo "  安装来源:  $PACKAGE（按 --skip-checksum 跳过 sha256 校验）"
  else
    echo "  安装来源:  $PACKAGE（sha256 校验：$SHA256SUMS_FILE）"
  fi
else
  echo "  安装来源:  $ROOT_DIR（解包目录）"
fi
echo "  安装目录:  $TARGET"
echo "  数据目录:  $DATA_DIR"
if [ "$SYSTEMD_OK" = "1" ]; then
  echo "  systemd:   $SYSTEMD_UNIT_DIR/$SERVICE_NAME.service（可用）"
else
  echo "  systemd:   $SYSTEMD_UNIT_DIR/$SERVICE_NAME.service（不可用）"
fi
if [ "$DIR_CHECK_FAILED" = "0" ]; then
  echo "  目录检查:  通过"
else
  echo "  目录检查:  未通过（见上）"
fi

# 先校验再动系统：校验不过，后面什么都不改。dry-run 也校验（只读），失败只警告。
CHECKSUM_FAILED=0
if [ "$SKIP_CHECKSUM" != "1" ]; then
  if [ -z "$PACKAGE" ]; then
    CHECKSUM_FAILED=1
  elif verify_package "$PACKAGE" "$SHA256SUMS_FILE"; then
    :
  else
    CHECKSUM_FAILED=1
  fi
fi

if [ "$DRY_RUN" = "1" ]; then
  if [ "$SKIP_CHECKSUM" = "1" ]; then
    echo "[dry-run] 跳过 sha256 校验（--skip-checksum）"
  elif [ -z "$PACKAGE" ]; then
    echo "[dry-run] 警告：没找到安装包，无法校验 sha256；实跑会拒绝安装" \
      "（用 --package <tar.gz>，或确认来源可信后加 --skip-checksum）"
  elif [ "$CHECKSUM_FAILED" = "1" ]; then
    echo "[dry-run] 警告：sha256 校验未通过（原因见上）；实跑会拒绝安装"
  fi
  if [ "$SYSTEMD_OK" != "1" ]; then
    echo "[dry-run] 警告：systemd 不可用（需要 systemctl，且存在 $SYSTEMD_RUNTIME_DIR）；" \
      "实跑会拒绝安装"
  fi
  if [ "$DIR_CHECK_FAILED" = "1" ]; then
    echo "[dry-run] 警告：目标目录检查未通过（原因见上）；实跑会拒绝安装"
  fi
  echo "[dry-run] 1) 解压安装来源到 $TARGET"
  echo "[dry-run] 2) 切换 symlink $PREFIX/current -> $TARGET"
  echo "[dry-run] 3) 安装 systemd unit 并 daemon-reload / enable --now"
  echo "[dry-run] 4) yanxin init --data-dir $DATA_DIR"
  echo "[dry-run] 5) yanxin doctor --data-dir $DATA_DIR"
  exit 0
fi

if [ "$(id -u)" != "0" ]; then
  echo "需要 root 权限（或使用 --dry-run 查看计划）" >&2
  exit 1
fi

if [ "$SYSTEMD_OK" != "1" ]; then
  echo "错误：systemd 不可用（需要 systemctl，且系统由 systemd 启动：$SYSTEMD_RUNTIME_DIR）。" >&2
  echo "      本安装器要注册 systemd 服务；在容器里请用 Docker 镜像，或只用 --dry-run 查看计划。" >&2
  exit 1
fi
if [ "$DIR_CHECK_FAILED" = "1" ]; then
  echo "错误：目标目录检查未通过（见上），拒绝安装。" >&2
  exit 1
fi

if [ "$SKIP_CHECKSUM" = "1" ]; then
  echo "警告：已按 --skip-checksum 跳过安装包 sha256 校验" >&2
elif [ "$CHECKSUM_FAILED" = "1" ]; then
  if [ -z "$PACKAGE" ]; then
    echo "错误：没找到安装包，无法校验 sha256。" >&2
    echo "      用 --package <yanxin-linux-x64.tar.gz> 指定安装包，" >&2
    echo "      或确认解包目录来源可信后显式加 --skip-checksum。" >&2
  fi
  exit 1
fi

mkdir -p "$TARGET"
if [ -n "$PACKAGE" ]; then
  # 安装源就是刚校验过的那个包，保证装上去的文件与校验和对应。
  tar -xzf "$PACKAGE" -C "$TARGET" --strip-components=1
else
  cp -R "$ROOT_DIR/." "$TARGET/"
fi
[ -x "$TARGET/bin/yanxin" ] || {
  echo "错误：安装目录里没有可执行的 bin/yanxin：$TARGET" >&2
  exit 1
}
ln -sfn "$TARGET" "$PREFIX/current"
mkdir -p "$SYSTEMD_UNIT_DIR"
install -m 0644 "$TARGET/systemd/$SERVICE_NAME.service" "$SYSTEMD_UNIT_DIR/$SERVICE_NAME.service"
systemctl daemon-reload
systemctl enable --now "$SERVICE_NAME"
"$PREFIX/current/bin/yanxin" init --data-dir "$DATA_DIR"
"$PREFIX/current/bin/yanxin" doctor --data-dir "$DATA_DIR"
echo "安装完成：$PREFIX/current"
