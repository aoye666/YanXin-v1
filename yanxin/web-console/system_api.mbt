///|
/// 系统设置 / 安全设置 / 备份与恢复（W6）。
///
/// 设置落在 `ui_prefs` 表（键值 JSON），备份复用 `foundation/storage` 的
/// 目录式备份，恢复到独立目录，绝不覆盖正在使用的数据库文件。

///|
fn pref_json(db : @storage.Db, key : String, fallback : Json) -> Json {
  let escaped = key.replace_all(old="'", new="''")
  let text = db.query_text("SELECT value FROM ui_prefs WHERE key = '" + escaped + "'") catch {
    _ => None
  }
  match text {
    Some(value) =>
      @json.parse(value) catch {
        _ => fallback
      }
    None => fallback
  }
}

///|
fn set_pref_json(db : @storage.Db, key : String, value : Json) -> Bool {
  let escaped = key.replace_all(old="'", new="''")
  let now = @env.now().to_string()
  db.exec(
    "INSERT OR REPLACE INTO ui_prefs (key, value, updated_at) VALUES ('" +
    escaped +
    "', '" +
    value.stringify().replace_all(old="'", new="''") +
    "', " +
    now +
    ")",
  ) catch {
    _ => return false
  }
  true
}

///|
/// 安全设置。
pub struct SecuritySettings {
  session_ttl_days : Int32
  login_max_failures : Int32
  login_lock_minutes : Int32
  csp_nonce : Bool
}

///|
pub fn default_security_settings() -> SecuritySettings {
  {
    session_ttl_days: 7,
    login_max_failures: 5,
    login_lock_minutes: 10,
    csp_nonce: true,
  }
}

///|
pub fn SecuritySettings::to_json(self : SecuritySettings) -> Json {
  Json::object({
    "session_ttl_days": Json::number(self.session_ttl_days.to_double()),
    "login_max_failures": Json::number(self.login_max_failures.to_double()),
    "login_lock_minutes": Json::number(self.login_lock_minutes.to_double()),
    "csp_nonce": Json::boolean(self.csp_nonce),
  })
}

///|
fn setting_int(value : Json, key : String, fallback : Int32) -> Int32 {
  match value {
    Object(map) =>
      match map.get(key) {
        Some(Number(number, ..)) => number.to_int()
        _ => fallback
      }
    _ => fallback
  }
}

///|
fn setting_bool(value : Json, key : String, fallback : Bool) -> Bool {
  match value {
    Object(map) =>
      match map.get(key) {
        Some(True) => true
        Some(False) => false
        _ => fallback
      }
    _ => fallback
  }
}

///|
fn setting_string(value : Json, key : String, fallback : String) -> String {
  match value {
    Object(map) =>
      match map.get(key) {
        Some(String(text)) => text
        _ => fallback
      }
    _ => fallback
  }
}

///|
pub fn load_security_settings(db : @storage.Db) -> SecuritySettings {
  let defaults = default_security_settings()
  let value = pref_json(db, "security_settings", defaults.to_json())
  {
    session_ttl_days: setting_int(value, "session_ttl_days", defaults.session_ttl_days),
    login_max_failures: setting_int(value, "login_max_failures", defaults.login_max_failures),
    login_lock_minutes: setting_int(value, "login_lock_minutes", defaults.login_lock_minutes),
    csp_nonce: setting_bool(value, "csp_nonce", defaults.csp_nonce),
  }
}

///|
pub fn save_security_settings(
  db : @storage.Db,
  body : Json,
) -> ActionOutcome {
  let current = load_security_settings(db)
  let ttl = setting_int(body, "session_ttl_days", current.session_ttl_days)
  let max_failures = setting_int(
    body,
    "login_max_failures",
    current.login_max_failures,
  )
  let lock_minutes = setting_int(
    body,
    "login_lock_minutes",
    current.login_lock_minutes,
  )
  guard ttl >= 1 && ttl <= 30 else {
    return ActionErr("session_ttl_days 必须在 1–30")
  }
  guard max_failures >= 1 && max_failures <= 20 else {
    return ActionErr("login_max_failures 必须在 1–20")
  }
  guard lock_minutes >= 1 && lock_minutes <= 120 else {
    return ActionErr("login_lock_minutes 必须在 1–120")
  }
  let updated = {
    session_ttl_days: ttl,
    login_max_failures: max_failures,
    login_lock_minutes: lock_minutes,
    csp_nonce: setting_bool(body, "csp_nonce", current.csp_nonce),
  }
  guard set_pref_json(db, "security_settings", updated.to_json()) else {
    return ActionErr("保存安全设置失败")
  }
  ActionOk(updated.to_json())
}

///|
/// 系统设置。
pub struct SystemSettings {
  name : String
  version : String
  timezone : String
  listen : String
  log_level : String
}

///|
pub fn default_system_settings() -> SystemSettings {
  {
    name: "yanxin",
    version: "0.1.0",
    timezone: "Asia/Shanghai",
    listen: "127.0.0.1",
    log_level: "info",
  }
}

///|
pub fn SystemSettings::to_json(self : SystemSettings) -> Json {
  Json::object({
    "name": Json::string(self.name),
    "version": Json::string(self.version),
    "timezone": Json::string(self.timezone),
    "listen": Json::string(self.listen),
    "log_level": Json::string(self.log_level),
  })
}

///|
pub fn load_system_settings(db : @storage.Db) -> SystemSettings {
  let defaults = default_system_settings()
  let value = pref_json(db, "system_settings", defaults.to_json())
  {
    name: setting_string(value, "name", defaults.name),
    version: setting_string(value, "version", defaults.version),
    timezone: setting_string(value, "timezone", defaults.timezone),
    listen: setting_string(value, "listen", defaults.listen),
    log_level: setting_string(value, "log_level", defaults.log_level),
  }
}

///|
pub fn save_system_settings(
  db : @storage.Db,
  body : Json,
) -> ActionOutcome {
  let current = load_system_settings(db)
  let updated = {
    name: setting_string(body, "name", current.name),
    version: setting_string(body, "version", current.version),
    timezone: setting_string(body, "timezone", current.timezone),
    listen: setting_string(body, "listen", current.listen),
    log_level: setting_string(body, "log_level", current.log_level),
  }
  guard updated.name != "" else { return ActionErr("系统名称不能为空") }
  guard updated.listen != "" else { return ActionErr("监听地址不能为空") }
  guard set_pref_json(db, "system_settings", updated.to_json()) else {
    return ActionErr("保存系统设置失败")
  }
  ActionOk(updated.to_json())
}

///|
/// 备份名必须是单段安全名，禁止路径穿越。
pub fn backup_name_ok(name : String) -> Bool {
  if name == "" || name == "." || name == ".." || name.contains("..") {
    return false
  }
  for ch in name {
    let ok = (ch >= '0' && ch <= '9') || (ch >= 'a' && ch <= 'z') ||
      (ch >= 'A' && ch <= 'Z') || ch == '_' || ch == '-' || ch == '.'
    guard ok else { return false }
  }
  true
}

///|
fn backup_root(data_dir : String) -> String {
  data_dir + "/backups"
}

///|
/// 列出数据目录下的备份（有 manifest.json 才算有效备份）。
pub async fn list_backups(data_dir : String) -> Array[Json] {
  let root = backup_root(data_dir)
  let entries = @fs.readdir(root) catch { _ => return [] }
  let items : Array[Json] = []
  for name in entries {
    guard backup_name_ok(name) else { continue }
    let path = root + "/" + name
    let kind = @fs.kind(path) catch { _ => @fs.FileKind::Unknown }
    if kind is @fs.FileKind::Directory {
      let manifest = @fs.read_file(path + "/manifest.json") catch { _ => continue }
      let text = manifest.text() catch { _ => continue }
      let parsed = @json.parse(text) catch { _ => continue }
      items.push(
        Json::object({
          "name": Json::string(name),
          "created_at": Json::string(setting_string(parsed, "created_at", "")),
          "format": Json::string(setting_string(parsed, "format", "")),
        }),
      )
    }
  }
  items
}

///|
/// 创建一次目录式备份（W6）。
pub async fn create_backup(
  app : ConsoleApp,
  body : Json,
) -> ActionOutcome {
  guard app.data_dir != "" else { return ActionErr("数据目录为空，无法备份") }
  let requested = body_string(body, "name")
  let name = if requested == "" {
    "backup-" + @env.now().to_string()
  } else {
    requested
  }
  guard backup_name_ok(name) else { return ActionErr("非法备份名：" + name) }
  let target = backup_root(app.data_dir) + "/" + name
  let exists = @fs.exists(target) catch { _ => false }
  guard !exists else { return ActionErr("备份已存在：" + name) }
  let info = @storage.backup_data_dir(app.data_dir, target) catch {
    _ => return ActionErr("备份失败")
  }
  ActionOk(
    Json::object({
      "name": Json::string(name),
      "backup_dir": Json::string(info.backup_dir),
      "created_at": Json::string(info.created_at),
    }),
  )
}

///|
/// 从备份恢复到独立目录（W6）：不覆盖当前数据目录，避免热替换正在使用的 SQLite 文件。
pub async fn restore_backup(
  app : ConsoleApp,
  body : Json,
) -> ActionOutcome {
  guard app.data_dir != "" else { return ActionErr("数据目录为空，无法恢复") }
  let name = body_string(body, "name")
  guard backup_name_ok(name) else { return ActionErr("非法备份名：" + name) }
  let source = backup_root(app.data_dir) + "/" + name
  let manifest = @fs.exists(source + "/manifest.json") catch { _ => false }
  guard manifest else { return ActionErr("备份不存在：" + name) }
  let target = match body_string(body, "target") {
    "" => app.data_dir + "/restores/" + name + "-" + @env.now().to_string()
    value => {
      let root = app.data_dir + "/restores/"
      guard !value.contains("..") && !value.has_prefix("/") &&
        value == backup_name_ok_filter(value) else {
        return ActionErr("恢复目标必须在 restores/ 下")
      }
      root + value
    }
  }
  @storage.restore_data_dir(source, target) catch {
    _ => return ActionErr("恢复失败")
  }
  ActionOk(
    Json::object({
      "name": Json::string(name),
      "target": Json::string(target),
    }),
  )
}

///|
/// 恢复目标只允许单段安全名。
fn backup_name_ok_filter(value : String) -> String {
  if backup_name_ok(value) { value } else { "" }
}
