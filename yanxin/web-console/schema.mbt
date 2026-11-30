///|
/// web-console 模块的数据库迁移。
///
/// - `admin_users`：单管理员账号（用户名 / 密码哈希 / 盐）
/// - `auth_sessions`：登录会话（token / 过期时间）
/// - `ui_prefs`：页面偏好（键值）
pub fn console_migration() -> @storage.Migration {
  @storage.Migration::new(
    1,
    "console_init",
    "CREATE TABLE IF NOT EXISTS admin_users (\n" +
    "  username TEXT PRIMARY KEY,\n" +
    "  password_hash TEXT NOT NULL,\n" +
    "  salt TEXT NOT NULL,\n" +
    "  created_at INTEGER NOT NULL,\n" +
    "  updated_at INTEGER NOT NULL\n" +
    ");\n" +
    "CREATE TABLE IF NOT EXISTS auth_sessions (\n" +
    "  token TEXT PRIMARY KEY,\n" +
    "  username TEXT NOT NULL,\n" +
    "  expires_at INTEGER NOT NULL,\n" +
    "  created_at INTEGER NOT NULL\n" +
    ");\n" +
    "CREATE INDEX IF NOT EXISTS idx_auth_sessions_expires\n" +
    "  ON auth_sessions(expires_at);\n" +
    "CREATE TABLE IF NOT EXISTS ui_prefs (\n" +
    "  key TEXT PRIMARY KEY,\n" +
    "  value TEXT NOT NULL,\n" +
    "  updated_at INTEGER NOT NULL\n" +
    ");",
  )
}
