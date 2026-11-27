///|
/// 创建并校正数据目录布局；幂等。
pub async fn ensure_layout(dirs : DataDirs) -> Unit {
  let dirs_to_create : Array[String] = [
    dirs.root,
    dirs.agents_dir,
    dirs.data_dir,
    dirs.plugins_dir,
    dirs.logs_dir,
    dirs.backups_dir,
    dirs.run_dir,
  ]
  for path in dirs_to_create {
    @fs.mkdir(path, permission=448, recursive=true, allow_exist=true)
  }
}

///|
/// 检查数据目录是否是合法布局（不创建）。
pub async fn check_layout(dirs : DataDirs) -> Array[String] {
  let missing : Array[String] = []
  let paths : Array[(String, String)] = [
    ("root", dirs.root),
    ("agents", dirs.agents_dir),
    ("data", dirs.data_dir),
    ("plugins", dirs.plugins_dir),
    ("logs", dirs.logs_dir),
    ("backups", dirs.backups_dir),
    ("run", dirs.run_dir),
  ]
  for pair in paths {
    let (_, path) = pair
    if !@fs.exists(path) {
      missing.push(path)
    }
  }
  missing
}
