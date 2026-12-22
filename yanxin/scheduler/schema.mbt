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

///|
/// 增量迁移：调度尝试记录（`fired` / `skipped` / `failed`）。
///
/// spec Boundaries-Always：「到点但不在窗口内 → 记 skipped，不投递」。
/// 原来的实现既不记 skipped，也不区分「没算过下一次」与「触发过」——
/// 这张表把每一次到点处理的结果落库，运维与控制台都能查。
pub fn scheduler_runs_migration() -> @storage.Migration {
  @storage.Migration::new(
    2,
    "scheduler_runs",
    "CREATE TABLE IF NOT EXISTS scheduled_job_runs (\n" +
    "  id INTEGER PRIMARY KEY AUTOINCREMENT,\n" +
    "  job_id TEXT NOT NULL,\n" +
    "  status TEXT NOT NULL,\n" +
    "  at_ms INTEGER NOT NULL,\n" +
    "  detail TEXT NOT NULL DEFAULT ''\n" +
    ");\n" +
    "CREATE INDEX IF NOT EXISTS idx_scheduled_job_runs_job\n" +
    "  ON scheduled_job_runs(job_id, at_ms);",
  )
}
