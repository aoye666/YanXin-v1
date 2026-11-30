///|
/// plugin-system 的数据库迁移。
///
/// 一张 `plugins` 表：安装记录 + 当前状态 + 最近错误。
/// 状态：`inactive` / `starting` / `active` / `stopping` / `degraded` / `failed`。
pub fn plugin_system_migration() -> @storage.Migration {
  @storage.Migration::new(
    1,
    "plugin_system_init",
    "CREATE TABLE IF NOT EXISTS plugins (\n" +
    "  id TEXT PRIMARY KEY,\n" +
    "  version TEXT NOT NULL,\n" +
    "  api_version TEXT NOT NULL,\n" +
    "  status TEXT NOT NULL,\n" +
    "  entry TEXT NOT NULL,\n" +
    "  permissions TEXT NOT NULL DEFAULT '',\n" +
    "  capabilities TEXT NOT NULL DEFAULT '',\n" +
    "  dir TEXT NOT NULL,\n" +
    "  installed_at INTEGER NOT NULL,\n" +
    "  updated_at INTEGER NOT NULL,\n" +
    "  last_error TEXT NOT NULL DEFAULT ''\n" +
    ");\n" +
    "CREATE INDEX IF NOT EXISTS idx_plugins_status ON plugins(status);",
  )
}
