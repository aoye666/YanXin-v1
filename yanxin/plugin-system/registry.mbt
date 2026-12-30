///|
/// 转义 SQL 字符串字面量里的单引号（同 memory 包的实现，包间不共享私有函数）。
fn escape_sql(value : String) -> String {
  value.replace_all(old="'", new="''")
}

///|
/// 注册表错误。
pub(all) suberror RegistryError {
  RegistryError(message~ : String)
}

///|
fn registry_error(message : String) -> RegistryError {
  RegistryError::RegistryError(message~)
}

///|
/// 插件状态（对应 `plugins.status`）。
pub(all) enum PluginStatus {
  Inactive
  Starting
  Active
  Stopping
  Degraded
  Failed
}

///|
pub fn PluginStatus::to_string(self : PluginStatus) -> String {
  match self {
    Inactive => "inactive"
    Starting => "starting"
    Active => "active"
    Stopping => "stopping"
    Degraded => "degraded"
    Failed => "failed"
  }
}

///|
pub fn PluginStatus::from_string(
  value : String,
) -> PluginStatus raise RegistryError {
  match value {
    "inactive" => Inactive
    "starting" => Starting
    "active" => Active
    "stopping" => Stopping
    "degraded" => Degraded
    "failed" => Failed
    _ => raise registry_error("未知插件状态：\{value}")
  }
}

///|
/// 已安装插件的记录。
pub struct PluginRecord {
  manifest : Manifest
  status : PluginStatus
  installed_at : UInt64
  last_error : String
}

///|
pub fn PluginRecord::manifest(self : PluginRecord) -> Manifest {
  self.manifest
}

///|
pub fn PluginRecord::status(self : PluginRecord) -> PluginStatus {
  self.status
}

///|
pub fn PluginRecord::installed_at(self : PluginRecord) -> UInt64 {
  self.installed_at
}

///|
pub fn PluginRecord::last_error(self : PluginRecord) -> String {
  self.last_error
}

///|
/// 扫描结果：成功解析的 manifest + 解析失败的（`dir -> 错误消息`）。
pub struct ScanResult {
  manifests : Array[Manifest]
  errors : Array[(String, String)]
}

///|
pub fn ScanResult::manifests(self : ScanResult) -> Array[Manifest] {
  self.manifests
}

///|
pub fn ScanResult::errors(self : ScanResult) -> Array[(String, String)] {
  self.errors
}

///|
/// 扫描插件目录：遍历 `plugins_dir/*/manifest.json`。
///
/// 坏 manifest **不会中断扫描**：记进 `errors`，继续下一个。
pub async fn scan_plugins(
  plugins_dir : String,
) -> ScanResult raise RegistryError {
  let manifests : Array[Manifest] = []
  let errors : Array[(String, String)] = []
  let exists = @fs.exists(plugins_dir) catch { _ => false }
  if !exists {
    return { manifests, errors, }
  }
  let entries = @fs.readdir(plugins_dir) catch {
    _ => raise registry_error("读取插件目录失败：\{plugins_dir}")
  }
  for entry in entries {
    let dir = plugins_dir + "/" + entry
    let kind = @fs.kind(dir) catch { _ => @fs.FileKind::Unknown }
    guard kind is @fs.FileKind::Directory else { continue }
    let manifest_path = dir + "/manifest.json"
    let manifest_exists = @fs.exists(manifest_path) catch { _ => false }
    if !manifest_exists {
      continue
    }
    let text = @fs.read_file(manifest_path) catch {
      _ => {
        errors.push((entry, "读取 manifest 失败"))
        continue
      }
    }
    let manifest = parse_manifest(text.text(), dir) catch {
      ManifestError::ManifestError(message~) => {
        errors.push((entry, message))
        continue
      }
      _ => {
        errors.push((entry, "manifest 解析失败"))
        continue
      }
    }
    manifests.push(manifest)
  }
  { manifests, errors, }
}

///|
/// 把 manifest 注册到数据库（幂等：已存在则更新版本与权限）。
pub fn register_plugin(
  db : @storage.Db,
  manifest : Manifest,
) -> Unit raise RegistryError {
  let now = @env.now()
  let permissions = StringBuilder()
  let mut first = true
  for permission in manifest.permissions() {
    if !first {
      permissions.write_string(",")
    }
    permissions.write_string(permission)
    first = false
  }
  let capabilities = StringBuilder()
  let mut first_cap = true
  for capability in manifest.capabilities() {
    if !first_cap {
      capabilities.write_string(",")
    }
    capabilities.write_string(capability)
    first_cap = false
  }
  let schema = manifest.config_schema()
  let sql = "INSERT OR REPLACE INTO plugins" +
    " (id, version, api_version, status, entry, permissions, capabilities, dir, installed_at, updated_at, last_error, config_schema)" +
    " VALUES ('" +
    escape_sql(manifest.id()) +
    "', '" +
    escape_sql(manifest.version()) +
    "', '" +
    escape_sql(manifest.api_version()) +
    "', 'inactive', '" +
    escape_sql(manifest.entry()) +
    "', '" +
    escape_sql(permissions.to_string()) +
    "', '" +
    escape_sql(capabilities.to_string()) +
    "', '" +
    escape_sql(manifest.dir()) +
    "', " +
    now.to_string() +
    ", " +
    now.to_string() +
    ", '', '" +
    escape_sql(if schema == "" { "{}" } else { schema }) +
    "')"
  db.exec(sql) catch {
    @storage.SqliteError::SqliteError(message~) =>
      raise registry_error("注册插件失败：\{message}")
    _ => raise registry_error("注册插件失败")
  }
}

///|
/// 更新插件状态。
pub fn set_plugin_status(
  db : @storage.Db,
  id : String,
  status : PluginStatus,
  last_error~ : String = "",
) -> Unit raise RegistryError {
  let now = @env.now()
  db.exec(
    "UPDATE plugins SET status = '" +
    status.to_string() +
    "', last_error = '" +
    escape_sql(last_error) +
    "', updated_at = " +
    now.to_string() +
    " WHERE id = '" +
    escape_sql(id) +
    "'",
  ) catch {
    @storage.SqliteError::SqliteError(message~) =>
      raise registry_error("更新插件状态失败：\{message}")
    _ => raise registry_error("更新插件状态失败")
  }
}

///|
/// 列出已注册插件。
pub fn list_plugins(
  db : @storage.Db,
) -> Array[PluginRecord] raise RegistryError {
  let rows = db.query_rows(
    "SELECT id, version, api_version, entry, permissions, capabilities, dir, status, installed_at, last_error, config_schema" +
    " FROM plugins ORDER BY id ASC",
  ) catch {
    @storage.SqliteError::SqliteError(message~) =>
      raise registry_error("列出插件失败：\{message}")
    _ => raise registry_error("列出插件失败")
  }
  let records : Array[PluginRecord] = []
  for row in rows {
    let permissions : Array[String] = []
    let permission_text = row.get_text(4)
    if permission_text != "" {
      for item in permission_text.split(",") {
        permissions.push(item.to_owned())
      }
    }
    let capabilities : Array[String] = []
    let capability_text = row.get_text(5)
    if capability_text != "" {
      for item in capability_text.split(",") {
        capabilities.push(item.to_owned())
      }
    }
    let manifest : Manifest = {
      id: row.get_text(0),
      version: row.get_text(1),
      api_version: row.get_text(2),
      plugin_type: "native",
      entry: row.get_text(3),
      permissions,
      capabilities,
      config_schema: if row.is_null(10) { "{}" } else { row.get_text(10) },
      dir: row.get_text(6),
    }
    let status = PluginStatus::from_string(row.get_text(7)) catch {
      _ => Failed
    }
    records.push({
      manifest,
      status,
      installed_at: row.get_int(8).to_uint64(),
      last_error: row.get_text(9),
    })
  }
  records
}

///|
/// 卸载：先按 id 停运行中的进程，再从数据库移除并删除磁盘目录。
///
/// 顺序不能反：目录删了再停，进程重启时找不到入口，而且正在跑的进程
/// 会继续持有旧文件；先停（`supervisor.mbt` 的 `stop_plugin_by_id`）
/// 再删注册表与目录。
pub async fn uninstall_plugin(
  db : @storage.Db,
  id : String,
) -> Unit raise RegistryError {
  stop_plugin_by_id(id)
  let record = list_plugins(db) catch { _ => [] }
  let mut dir = ""
  for item in record {
    if item.manifest().id() == id {
      dir = item.manifest().dir()
    }
  }
  guard dir != "" else { raise registry_error("插件不存在：\{id}") }
  db.exec("DELETE FROM plugins WHERE id = '" + escape_sql(id) + "'") catch {
    @storage.SqliteError::SqliteError(message~) =>
      raise registry_error("删除插件记录失败：\{message}")
    _ => raise registry_error("删除插件记录失败")
  }
  @fs.rmdir(dir, recursive=true) catch {
    _ => raise registry_error("删除插件目录失败：\{dir}")
  }
}
