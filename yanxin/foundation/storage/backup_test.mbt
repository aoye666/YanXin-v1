///|
async test "备份并恢复到新目录" {
  let root = @fs.tmpdir(prefix="yanxin-backup-")
  let source = root + "/source"
  let backup = root + "/backup"
  let target = root + "/target"
  @fs.mkdir(source + "/sub", recursive=true, allow_exist=true)
  @fs.write_file(source + "/config.yml", @utf8.encode("log_level: info\n"))
  @fs.write_file(source + "/sub/note.txt", @utf8.encode("hello backup\n"))
  let _ = @storage.backup_data_dir(source, backup) catch {
    _ => fail("backup failed")
  }
  @storage.restore_data_dir(backup, target) catch {
    _ => fail("restore failed")
  }
  assert_true(@fs.exists(target + "/config.yml"))
  assert_eq(@fs.read_file(target + "/config.yml").text(), "log_level: info\n")
  assert_eq(@fs.read_file(target + "/sub/note.txt").text(), "hello backup\n")
  @fs.rmdir(root, recursive=true)
}

///|
async test "损坏备份被拒绝" {
  let root = @fs.tmpdir(prefix="yanxin-backup-bad-")
  let backup = root + "/backup"
  let target = root + "/target"
  @fs.mkdir(backup, recursive=true, allow_exist=true)
  try {
    @storage.restore_data_dir(backup, target)
    fail("expected BackupError")
  } catch {
    @storage.BackupError::BackupError(message~) =>
      assert_true(message.contains("manifest"))
    _ => fail("unexpected error")
  }
  @fs.rmdir(root, recursive=true)
}
