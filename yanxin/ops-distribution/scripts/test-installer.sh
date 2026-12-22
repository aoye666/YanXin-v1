#!/bin/sh
# 安装器回归测试：在沙箱里验证 install.sh / upgrade.sh 的校验与回滚路径。
#
# 不碰宿主机的 /opt、/var/lib、systemd：
#   - PREFIX / DATA_DIR / SYSTEMD_UNIT_DIR 全部指到临时目录；
#   - PATH 前面放假的 `id`（冒充 root）与 `systemctl`（只记日志，可注入启动失败）。
#
# 被测的 yanxin 二进制：给了 YANXIN_BIN 就用真实二进制（真 init/doctor/backup/restore），
# 否则用等价语义的 shell 桩。
#
# 用法: test-installer.sh            # 桩
#       YANXIN_BIN=/path/to/yanxin test-installer.sh   # 真实二进制
set -eu

HERE=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
OPS_DIR=$(CDPATH= cd -- "$HERE/.." && pwd)
INSTALL_SH="$OPS_DIR/installer/install.sh"
UPGRADE_SH="$OPS_DIR/installer/upgrade.sh"
UNIT_SRC="$OPS_DIR/systemd/yanxin.service"

# 沙箱里要放可执行的假 id / systemctl 与 yanxin，所以工作目录必须允许执行；
# /tmp 常常是 noexec 挂载，放不进去就换到 $HOME/.cache。
pick_work_base() {
  for base in "${YANXIN_TEST_TMPDIR:-}" "${TMPDIR:-}" /tmp \
    "${XDG_CACHE_HOME:-$HOME/.cache}"; do
    [ -n "$base" ] && [ -d "$base" ] && [ -w "$base" ] || continue
    probe="$base/yanxin-ops-probe.$$"
    printf '#!/bin/sh\nexit 0\n' > "$probe" 2>/dev/null || continue
    if chmod +x "$probe" 2>/dev/null && "$probe" 2>/dev/null; then
      rm -f "$probe"
      echo "$base"
      return 0
    fi
    rm -f "$probe"
  done
  return 1
}

WORK_BASE=$(pick_work_base) || {
  echo "找不到可执行的工作目录（试过 YANXIN_TEST_TMPDIR / TMPDIR / /tmp / ~/.cache）" >&2
  exit 1
}
WORK=$(mktemp -d "$WORK_BASE/yanxin-ops-installer.XXXXXX")
trap 'rm -rf "$WORK"' EXIT
PASSED=0
FAILED=0
OUT="$WORK/last-output.log"

fail() {
  echo "FAIL: $*" >&2
  echo "--- 最近一次命令输出 ---" >&2
  cat "$OUT" >&2 || true
  FAILED=$((FAILED + 1))
}

ok() {
  echo "ok   $1"
  PASSED=$((PASSED + 1))
}

# 断言命令成功 / 失败。
expect_ok() {
  if "$@" > "$OUT" 2>&1; then return 0; fi
  fail "命令应当成功: $*"
  return 1
}

expect_fail() {
  if "$@" > "$OUT" 2>&1; then
    fail "命令应当失败: $*"
    return 1
  fi
  return 0
}

expect_symlink() {
  [ "$(readlink "$1" 2>/dev/null || true)" = "$2" ] || {
    fail "symlink $1 应指向 $2（实际 $(readlink "$1" 2>/dev/null || echo 无)）"
    return 1
  }
}

expect_file() {
  [ -f "$1" ] || { fail "应存在文件 $1"; return 1; }
}

expect_no_file() {
  [ ! -e "$1" ] || { fail "不应存在 $1"; return 1; }
}

expect_output() {
  grep -qF -- "$1" "$OUT" || { fail "输出里应包含：$1"; return 1; }
}

expect_systemctl_log() {
  grep -qF -- "$1" "$SYSTEMCTL_LOG" || { fail "systemctl 日志里应包含：$1"; return 1; }
}

# ---- 假 id / systemctl ----
SHIM="$WORK/shim"
mkdir -p "$SHIM"
cat > "$SHIM/id" <<'EOF'
#!/bin/sh
# 沙箱里冒充 root
if [ "${1:-}" = "-u" ]; then echo 0; else echo "uid=0(root)"; fi
EOF
cat > "$SHIM/systemctl" <<'EOF'
#!/bin/sh
# 假 systemctl：动作记到 $SYSTEMCTL_LOG；$SYSTEMCTL_FAIL_START 存在时 start 失败。
echo "$*" >> "$SYSTEMCTL_LOG"
if [ "${1:-}" = "start" ] && [ -n "${SYSTEMCTL_FAIL_START:-}" ] && [ -f "$SYSTEMCTL_FAIL_START" ]; then
  echo "fake systemctl: start failed" >&2
  exit 1
fi
exit 0
EOF
chmod +x "$SHIM/id" "$SHIM/systemctl"
export PATH="$SHIM:$PATH"
export SYSTEMCTL_LOG="$WORK/systemctl.log"
: > "$SYSTEMCTL_LOG"

# ---- 被测的 yanxin 二进制 ----
REAL_BIN="${YANXIN_BIN:-}"

# 写一个 yanxin 可执行到 $1。
make_bin() {
  dest="$1"
  if [ -n "$REAL_BIN" ]; then
    cp "$REAL_BIN" "$dest"
    chmod +x "$dest"
    return 0
  fi
  cat > "$dest" <<'EOF'
#!/bin/sh
# 桩：语义与真实二进制的 init / doctor / backup / restore 对齐（目录式备份 + manifest）。
data_dir=""
out=""
from=""
cmd="${1:-}"
shift || true
while [ "$#" -gt 0 ]; do
  case "$1" in
    --data-dir) data_dir="$2"; shift ;;
    --out) out="$2"; shift ;;
    --from) from="$2"; shift ;;
  esac
  shift
done
case "$cmd" in
  version) echo '{"version":"stub","git_sha":"stub"}' ;;
  init)
    for sub in agents data plugins logs backups run; do mkdir -p "$data_dir/$sub"; done
    [ -f "$data_dir/config.yml" ] || echo "log_level: info" > "$data_dir/config.yml"
    echo "init ok: $data_dir"
    ;;
  doctor)
    for sub in agents data plugins logs backups run; do
      [ -d "$data_dir/$sub" ] || { echo "missing $data_dir/$sub"; exit 1; }
    done
    echo "doctor ok: $data_dir"
    ;;
  backup)
    mkdir -p "$out"
    base=$(basename "$out")
    tar -C "$data_dir" --exclude="./backups/$base" -cf - . | tar -C "$out" -xf -
    echo '{"format":"yanxin-directory-backup","version":1}' > "$out/manifest.json"
    echo "backup ok: $out"
    ;;
  restore)
    [ -f "$from/manifest.json" ] || { echo "备份缺少 manifest.json"; exit 1; }
    tar -C "$from" -cf - . | tar -C "$data_dir" -xf -
    echo "restore ok: $data_dir"
    ;;
  *) echo "stub: unknown command $cmd" >&2; exit 2 ;;
esac
EOF
  chmod +x "$dest"
}

# 写一个"新版本 doctor 失败且写过数据目录"的 yanxin：真实命令转给 $2，
# doctor 先往数据目录里丢一个脏文件再失败（模拟新版本迁移写坏数据）。
make_bad_doctor_bin() {
  dest="$1"
  real="$2"
  cat > "$dest" <<EOF
#!/bin/sh
if [ "\${1:-}" = "doctor" ]; then
  shift
  while [ "\$#" -gt 0 ]; do
    if [ "\$1" = "--data-dir" ]; then
      mkdir -p "\$2/data"
      echo "written by the new version" > "\$2/data/garbage-from-new-version"
    fi
    shift
  done
  echo "fake doctor failure" >&2
  exit 1
fi
exec "$real" "\$@"
EOF
  chmod +x "$dest"
}

# 组一个发行包：make_package <输出目录> <版本> [bin 覆盖]
# 产出 <输出目录>/yanxin-linux-x64.tar.gz 与 SHA256SUMS，并留下解包目录 <输出目录>/yanxin-<版本>。
make_package() {
  out_dir="$1"
  version="$2"
  bin_override="${3:-}"
  stage="$out_dir/yanxin-$version"
  mkdir -p "$stage/bin" "$stage/systemd" "$stage/installer"
  cp "$UNIT_SRC" "$stage/systemd/"
  cp "$OPS_DIR/installer/install.sh" "$OPS_DIR/installer/upgrade.sh" "$OPS_DIR/installer/uninstall.sh" "$stage/installer/"
  chmod +x "$stage/installer/"*.sh
  printf '%s\n' "$version" > "$stage/VERSION"
  printf '%s\n' "0123456789abcdef0123456789abcdef01234567" > "$stage/GIT_SHA"
  if [ -n "$bin_override" ]; then
    cp "$bin_override" "$stage/bin/yanxin"
    chmod +x "$stage/bin/yanxin"
  else
    make_bin "$stage/bin/yanxin"
  fi
  tar -czf "$out_dir/yanxin-linux-x64.tar.gz" -C "$out_dir" "yanxin-$version"
  (cd "$out_dir" && sha256sum "yanxin-linux-x64.tar.gz" > SHA256SUMS)
}

# 造一个"内容被改过、但仍是合法 tar.gz"的包：<版本> 顶层目录里多一个文件。
# 拿它去对原始的 SHA256SUMS 校验，就该被判成不匹配。
# make_tampered <包目录> <版本> <输出包>
make_tampered() {
  pkg_dir="$1"
  version="$2"
  out_pkg="$3"
  echo "tampered" > "$pkg_dir/yanxin-$version/TAMPERED"
  tar -czf "$out_pkg" -C "$pkg_dir" "yanxin-$version"
}

# ---- 场景 1：install.sh --dry-run 只打印计划，不动任何目录 ----
DL="$WORK/download"
mkdir -p "$DL"
make_package "$DL" "0.1.0"
PREFIX="$WORK/opt"
DATA_DIR="$WORK/var"
SYSTEMD_UNIT_DIR="$WORK/systemd"
# 容器里没有 /run/systemd/system；把 systemd 运行时目录指到沙箱里，配合假 systemctl。
SYSTEMD_RUNTIME_DIR="$WORK/systemd-runtime"
mkdir -p "$SYSTEMD_RUNTIME_DIR"
export PREFIX DATA_DIR SYSTEMD_UNIT_DIR SYSTEMD_RUNTIME_DIR
: > "$SYSTEMCTL_LOG"

if expect_ok sh "$DL/yanxin-0.1.0/installer/install.sh" --dry-run; then
  if expect_output "[dry-run]" && expect_output "sha256 校验通过" &&
    [ ! -e "$PREFIX" ] && [ ! -e "$DATA_DIR" ]; then
    ok "install --dry-run 打印计划且不写任何目录"
  else
    fail "install --dry-run 留下了副作用或没打印计划"
  fi
fi

# ---- 场景 2：sha256 不匹配 → 拒绝安装，什么都不改 ----
TAMPERED="$WORK/tampered"
mkdir -p "$TAMPERED"
make_tampered "$DL" "0.1.0" "$TAMPERED/yanxin-linux-x64.tar.gz"
if expect_fail sh "$DL/yanxin-0.1.0/installer/install.sh" --package "$TAMPERED/yanxin-linux-x64.tar.gz" --sha256sums "$DL/SHA256SUMS"; then
  if expect_output "sha256 不匹配" && [ ! -e "$PREFIX" ]; then
    ok "install：sha256 不匹配时拒绝安装且不建目录"
  else
    fail "install：sha256 不匹配时的行为不对"
  fi
fi

# ---- 场景 3：缺 SHA256SUMS → 拒绝安装 ----
if expect_fail sh "$DL/yanxin-0.1.0/installer/install.sh" --package "$DL/yanxin-linux-x64.tar.gz" --sha256sums "$DL/nonexistent-SHA256SUMS"; then
  if expect_output "缺少 SHA256SUMS" && [ ! -e "$PREFIX" ]; then
    ok "install：缺 SHA256SUMS 时拒绝安装"
  else
    fail "install：缺 SHA256SUMS 时的行为不对"
  fi
fi

# ---- 场景 4：正常安装（自动发现旁边的发行包） ----
mkdir -p "$SYSTEMD_UNIT_DIR"
if expect_ok sh "$DL/yanxin-0.1.0/installer/install.sh"; then
  if expect_output "sha256 校验通过" &&
    expect_file "$PREFIX/0.1.0/bin/yanxin" &&
    expect_symlink "$PREFIX/current" "$PREFIX/0.1.0" &&
    expect_file "$SYSTEMD_UNIT_DIR/yanxin.service" &&
    [ -d "$DATA_DIR" ] && expect_systemctl_log "daemon-reload" &&
    expect_systemctl_log "enable --now yanxin"; then
    ok "install：校验 → 解压 → symlink → unit → init/doctor"
  else
    fail "install：安装结果不对"
  fi
fi

# ---- 场景 5：重复安装幂等（数据目录里已有的文件不动） ----
mkdir -p "$DATA_DIR/data"
echo "user data" > "$DATA_DIR/data/marker.txt"
if expect_ok sh "$DL/yanxin-0.1.0/installer/install.sh"; then
  if [ "$(cat "$DATA_DIR/data/marker.txt")" = "user data" ] &&
    expect_symlink "$PREFIX/current" "$PREFIX/0.1.0"; then
    ok "install：重复执行不破坏数据"
  else
    fail "install：重复执行破坏了数据"
  fi
fi

# ---- 场景 6：没有发行包时必须显式 --skip-checksum ----
STANDALONE="$WORK/standalone"
mkdir -p "$STANDALONE"
cp -R "$DL/yanxin-0.1.0" "$STANDALONE/"
if expect_fail sh "$STANDALONE/yanxin-0.1.0/installer/install.sh"; then
  if expect_output "无法校验 sha256"; then
    ok "install：找不到发行包且没给 --skip-checksum 时拒绝"
  else
    fail "install：找不到发行包时的报错不对"
  fi
fi

# ---- 场景 6a：systemd 不可用 → 拒绝安装，不碰任何目录 ----
NOSYS_PREFIX="$WORK/opt-nosystemd"
if env PREFIX="$NOSYS_PREFIX" SYSTEMD_RUNTIME_DIR="$WORK/no-systemd" \
  sh "$DL/yanxin-0.1.0/installer/install.sh" > "$OUT" 2>&1; then
  fail "install：systemd 不可用时应当拒绝"
else
  if expect_output "systemd 不可用" && [ ! -e "$NOSYS_PREFIX" ]; then
    ok "install：systemd 不可用时拒绝安装且不建目录"
  else
    fail "install：systemd 不可用时的行为不对"
  fi
fi

# ---- 场景 6b：目标目录不可写 → 拒绝安装 ----
RO_DIR="$WORK/readonly"
RK_DIR="$RO_DIR/opt"
mkdir -p "$RO_DIR"
chmod 0555 "$RO_DIR"
if env PREFIX="$RK_DIR" sh "$DL/yanxin-0.1.0/installer/install.sh" > "$OUT" 2>&1; then
  chmod 0755 "$RO_DIR"
  fail "install：目标目录不可写时应当拒绝"
else
  if expect_output "目标目录检查未通过" && [ ! -e "$RK_DIR" ]; then
    ok "install：目标目录不可写时拒绝安装且不建目录"
  else
    fail "install：目标目录不可写时的行为不对"
  fi
  chmod 0755 "$RO_DIR"
fi

# ---- 场景 7：upgrade.sh sha256 不匹配 → 拒绝升级，服务与数据都不动 ----
UP="$WORK/upgrade"
mkdir -p "$UP"
make_package "$UP" "0.2.0"
make_tampered "$UP" "0.2.0" "$TAMPERED/yanxin-linux-x64.tar.gz"
: > "$SYSTEMCTL_LOG"
if expect_fail sh "$UPGRADE_SH" --package "$TAMPERED/yanxin-linux-x64.tar.gz" --sha256sums "$UP/SHA256SUMS"; then
  if expect_output "sha256 不匹配" &&
    expect_symlink "$PREFIX/current" "$PREFIX/0.1.0" &&
    [ ! -s "$SYSTEMCTL_LOG" ] && [ ! -d "$PREFIX/0.2.0" ]; then
    ok "upgrade：sha256 不匹配时拒绝升级且不碰服务与数据"
  else
    fail "upgrade：sha256 不匹配时的行为不对"
  fi
fi

# ---- 场景 8：正常升级 ----
if expect_ok sh "$UPGRADE_SH" --package "$UP/yanxin-linux-x64.tar.gz"; then
  if expect_output "sha256 校验通过" &&
    expect_symlink "$PREFIX/current" "$PREFIX/0.2.0" &&
    [ "$(cat "$DATA_DIR/data/marker.txt")" = "user data" ] &&
    expect_output "升级完成：0.2.0"; then
    ok "upgrade：校验 → 停服务 → 备份 → 切版本 → 启动 → doctor"
  else
    fail "upgrade：升级结果不对"
  fi
fi

# ---- 场景 9：新版本 doctor 失败 → 回滚 symlink 并恢复备份数据 ----
BAD="$WORK/bad"
mkdir -p "$BAD"
make_package "$BAD" "0.3.0"
make_bad_doctor_bin "$WORK/bad-yanxin" "$PREFIX/0.2.0/bin/yanxin"
cp "$WORK/bad-yanxin" "$BAD/yanxin-0.3.0/bin/yanxin"
rm -f "$BAD/yanxin-linux-x64.tar.gz" "$BAD/SHA256SUMS"
tar -czf "$BAD/yanxin-linux-x64.tar.gz" -C "$BAD" "yanxin-0.3.0"
(cd "$BAD" && sha256sum "yanxin-linux-x64.tar.gz" > SHA256SUMS)
: > "$SYSTEMCTL_LOG"
if expect_fail sh "$UPGRADE_SH" --package "$BAD/yanxin-linux-x64.tar.gz"; then
  FAILED_DIR=$(ls -d "$DATA_DIR".failed-* 2>/dev/null | head -n 1 || true)
  if expect_output "回滚：doctor 失败" &&
    expect_symlink "$PREFIX/current" "$PREFIX/0.2.0" &&
    expect_no_file "$DATA_DIR/data/garbage-from-new-version" &&
    [ "$(cat "$DATA_DIR/data/marker.txt" 2>/dev/null || true)" = "user data" ] &&
    [ -n "$FAILED_DIR" ] && [ -f "$FAILED_DIR/data/garbage-from-new-version" ] &&
    expect_output "数据已从备份恢复" &&
    tail -n 1 "$SYSTEMCTL_LOG" | grep -q "^start yanxin"; then
    ok "upgrade：doctor 失败时回滚 symlink 并从备份恢复数据（失败现场另存）"
  else
    fail "upgrade：doctor 失败后的回滚不完整"
  fi
fi

# ---- 场景 10：新版本启动失败 → 回滚 symlink 并恢复备份数据 ----
STARTFAIL="$WORK/startfail"
mkdir -p "$STARTFAIL"
make_package "$STARTFAIL" "0.4.0"
: > "$SYSTEMCTL_LOG"
if SYSTEMCTL_FAIL_START="$WORK/fail-start" sh -c 'touch "$SYSTEMCTL_FAIL_START"; exec sh "$0" "$@"' "$UPGRADE_SH" --package "$STARTFAIL/yanxin-linux-x64.tar.gz" > "$OUT" 2>&1; then
  fail "upgrade：启动失败时应当返回非零"
else
  if expect_output "回滚：启动失败" &&
    expect_symlink "$PREFIX/current" "$PREFIX/0.2.0" &&
    [ "$(cat "$DATA_DIR/data/marker.txt" 2>/dev/null || true)" = "user data" ] &&
    expect_output "数据已从备份恢复"; then
    ok "upgrade：启动失败时回滚 symlink 并从备份恢复数据"
  else
    fail "upgrade：启动失败后的回滚不完整"
  fi
fi

# ---- 场景 11：包不完整（缺 bin/yanxin）→ 回滚，且不动数据 ----
BROKEN="$WORK/broken"
mkdir -p "$BROKEN"
make_package "$BROKEN" "0.5.0"
rm -f "$BROKEN/yanxin-0.5.0/bin/yanxin"
rm -f "$BROKEN/yanxin-linux-x64.tar.gz" "$BROKEN/SHA256SUMS"
tar -czf "$BROKEN/yanxin-linux-x64.tar.gz" -C "$BROKEN" "yanxin-0.5.0"
(cd "$BROKEN" && sha256sum "yanxin-linux-x64.tar.gz" > SHA256SUMS)
: > "$SYSTEMCTL_LOG"
FAILED_DIRS_BEFORE=$(ls -d "$DATA_DIR".failed-* 2>/dev/null | sort || true)
if expect_fail sh "$UPGRADE_SH" --package "$BROKEN/yanxin-linux-x64.tar.gz"; then
  FAILED_DIRS_AFTER=$(ls -d "$DATA_DIR".failed-* 2>/dev/null | sort || true)
  if expect_output "回滚：解包不完整" &&
    expect_output "无需恢复" &&
    expect_symlink "$PREFIX/current" "$PREFIX/0.2.0" &&
    [ "$FAILED_DIRS_BEFORE" = "$FAILED_DIRS_AFTER" ]; then
    ok "upgrade：解包不完整时回滚 symlink，数据没动就不恢复"
  else
    fail "upgrade：解包不完整时的回滚不对"
  fi
fi

echo ""
echo "test-installer: $PASSED passed, $FAILED failed"
[ "$FAILED" = "0" ]
