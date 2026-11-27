///|
/// scheduler 的数据库迁移。
pub fn scheduler_migration() -> @storage.Migration {
  @storage.Migration::new(
    1,
    "scheduler_init",
    "CREATE TABLE IF NOT EXISTS scheduled_jobs (\n" +
    "  id TEXT PRIMARY KEY,\n" +
    "  name TEXT NOT NULL,\n" +
    "  kind TEXT NOT NULL,\n" +
    "  spec TEXT NOT NULL,\n" +
    "  payload TEXT NOT NULL DEFAULT '',\n" +
    "  window_json TEXT NOT NULL DEFAULT '',\n" +
    "  enabled INTEGER NOT NULL DEFAULT 1,\n" +
    "  next_fire_at INTEGER,\n" +
    "  last_fired_at INTEGER,\n" +
    "  created_at INTEGER NOT NULL,\n" +
    "  updated_at INTEGER NOT NULL\n" +
    ");\n" +
    "CREATE INDEX IF NOT EXISTS idx_scheduled_jobs_enabled\n" +
    "  ON scheduled_jobs(enabled, next_fire_at);",
  )
}
