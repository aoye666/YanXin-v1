///|
/// 目录式备份：复制整个数据目录 + 写入 manifest。第一版不做压缩，便于跨平台和恢复。
pub struct BackupInfo {
  source : String
  backup_dir : String
  created_at : String
}

///|
fn join_path(a : String, b : String) -> String {
  if a.has_suffix("/") {
    a + b
  } else {
    a + "/" + b
  }
}

///|
async fn copy_tree(
  source : String,
  target : String,
  exclude~ : String = "",
) -> Unit {
  @fs.mkdir(target, recursive=true, allow_exist=true)
  let entries = @fs.readdir(source, include_hidden=true)
  for name in entries {
    let src_path = join_path(source, name)
    let dst_path = join_path(target, name)
    if exclude != "" &&
      (src_path == exclude || src_path.has_prefix(exclude + "/")) {
      continue
    }
    let kind = @fs.kind(src_path)
    if kind == @fs.FileKind::Directory {
      copy_tree(src_path, dst_path, exclude~)
    } else if kind == @fs.FileKind::Regular {
      let data = @fs.read_file(src_path)
      @fs.write_file(
        dst_path,
        data,
        create_mode=@fs.CreateMode::CreateOrTruncate,
        permission=384,
      )
    }
  }
}

///|
/// 备份整个数据目录到 backup_dir；返回 manifest 信息。
pub async fn backup_data_dir(
  source : String,
  backup_dir : String,
) -> BackupInfo {
  @fs.mkdir(backup_dir, recursive=true, allow_exist=true)
  let exclude = if backup_dir.has_prefix(source) { backup_dir } else { "" }
  copy_tree(source, backup_dir, exclude~)
  let created_at = @env.now().to_string()
  let manifest = Json::object({
    "format": Json::string("yanxin-directory-backup"),
    "version": Json::number(1.0),
    "source": Json::string(source),
    "created_at": Json::string(created_at),
  })
  @fs.write_file(
    join_path(backup_dir, "manifest.json"),
    @utf8.encode(manifest.stringify() + "\n"),
    create_mode=@fs.CreateMode::CreateOrTruncate,
    permission=384,
  )
  { source, backup_dir, created_at, }
}

///|
/// 从备份目录恢复到 target；target 必须不存在或为空目录（由调用方保证）。
pub async fn restore_data_dir(backup_dir : String, target : String) -> Unit {
  let manifest = join_path(backup_dir, "manifest.json")
  if !@fs.exists(manifest) {
    raise storage_error("备份缺少 manifest.json")
  }
  let parsed = @json.parse(@fs.read_file(manifest).text()) catch {
    _ => raise storage_error("备份 manifest 不是合法 JSON")
  }
  match parsed {
    Object(map) =>
      match map.get("format") {
        Some(String("yanxin-directory-backup")) => ()
        _ => raise storage_error("备份格式不匹配")
      }
    _ => raise storage_error("备份 manifest 不是对象")
  }
  copy_tree(backup_dir, target)
}

///|
pub suberror BackupError {
  BackupError(message~ : String)
}

///|
fn storage_error(message : String) -> BackupError {
  BackupError::BackupError(message~)
}
