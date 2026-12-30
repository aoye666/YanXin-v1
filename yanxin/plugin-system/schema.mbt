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

///|
/// 插件存储表：`host/storage.get|set` 的落库处。
///
/// `(plugin_id, key)` 是主键：每个插件只能看到自己的命名空间。
/// 值是 JSON 文本（插件传什么类型，读回去就是什么类型）。
pub fn plugin_storage_migration() -> @storage.Migration {
  @storage.Migration::new(
    2,
    "plugin_storage_init",
    "CREATE TABLE IF NOT EXISTS plugin_storage (\n" +
    "  plugin_id TEXT NOT NULL,\n" +
    "  key TEXT NOT NULL,\n" +
    "  value TEXT NOT NULL,\n" +
    "  updated_at INTEGER NOT NULL,\n" +
    "  PRIMARY KEY (plugin_id, key)\n" +
    ");",
  )
}

///|
/// 增量迁移：P6 插件 configSchema 落库，供控制台配置表单直接读取。
/// 空字符串视为无 schema，回退到 manifest 扫描结果。
pub fn plugin_config_schema_migration() -> @storage.Migration {
  @storage.Migration::new(
    3,
    "plugin_config_schema",
    "ALTER TABLE plugins ADD COLUMN config_schema TEXT NOT NULL DEFAULT '{}';",
  )
}

///|
/// plugin-system 的全部迁移（供 cmd / 控制台 / 测试统一注册）。
pub fn plugin_system_migrations() -> Array[@storage.Migration] {
  [
    plugin_system_migration(),
    plugin_storage_migration(),
    plugin_config_schema_migration(),
  ]
}
