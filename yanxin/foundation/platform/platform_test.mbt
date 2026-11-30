///|
test "data_dirs 从根目录派生路径" {
  let dirs = @platform.data_dirs("/tmp/yanxin-root")
  assert_eq(dirs.root, "/tmp/yanxin-root")
  assert_eq(dirs.config_file, "/tmp/yanxin-root/config.yml")
  assert_eq(dirs.agents_dir, "/tmp/yanxin-root/agents")
  assert_eq(dirs.db_file, "/tmp/yanxin-root/data/yanxin.db")
  assert_eq(dirs.logs_dir, "/tmp/yanxin-root/logs")
  assert_eq(dirs.backups_dir, "/tmp/yanxin-root/backups")
  assert_eq(dirs.run_dir, "/tmp/yanxin-root/run")
  assert_eq(
    @platform.agent_dir(dirs, "xiaoyan"),
    "/tmp/yanxin-root/agents/xiaoyan",
  )
  assert_eq(
    @platform.socket_path(dirs, "core"),
    "/tmp/yanxin-root/run/core.sock",
  )
}

///|
async test "ensure_layout 创建完整目录且幂等" {
  let root = @fs.tmpdir(prefix="yanxin-platform-")
  let dirs = @platform.data_dirs(root)
  @platform.ensure_layout(dirs)
  @platform.ensure_layout(dirs)
  assert_true(@fs.exists(dirs.root))
  assert_true(@fs.exists(dirs.agents_dir))
  assert_true(@fs.exists(dirs.data_dir))
  assert_true(@fs.exists(dirs.plugins_dir))
  assert_true(@fs.exists(dirs.logs_dir))
  assert_true(@fs.exists(dirs.backups_dir))
  assert_true(@fs.exists(dirs.run_dir))
  let missing = @platform.check_layout(dirs)
  assert_eq(missing.length(), 0)
  @fs.rmdir(root, recursive=true)
}
