///|
/// 一个数据库迁移。`name` 全局唯一，是去重主键；`version` 只作审计/诊断。
pub struct Migration {
  version : Int32
  name : String
  sql : String
}

///|
pub fn Migration::new(
  version : Int32,
  name : String,
  sql : String,
) -> Migration {
  { version, name, sql, }
}

///|
fn escape_sql_string(value : String) -> String {
  value.replace_all(old="'", new="''")
}

///|
/// 新版迁移表：`name` 主键，`version` 仅作审计。
fn create_table_sql() -> String {
  "CREATE TABLE IF NOT EXISTS schema_migrations (\n" +
  "  version INTEGER NOT NULL,\n" +
  "  name TEXT NOT NULL PRIMARY KEY,\n" +
  "  applied_at TEXT NOT NULL\n" +
  ")"
}

///|
/// 确保迁移表存在，并把旧版（`version` 主键）就地升级为 `name` 主键。
///
/// 为什么必须升级：各模块的迁移都从 `version = 1` 开始
/// （`console_init` / `agent_engine_init` / `usage_migration` …）。
/// 旧实现用「`version <= current` 就跳过」判重，于是第二个模块的迁移会被
/// 整条跳过——实测先跑 gateway 再起 console 时 `admin_users` 表根本不存在，
/// 控制台登录必然 500。改成按 `name` 判重后，多模块迁移可以共存。
fn ensure_migrations_table(db : Db) -> Unit raise SqliteError {
  let existing = db.query_text(
    "SELECT sql FROM sqlite_master WHERE type = 'table' AND name = 'schema_migrations'",
  )
  match existing {
    None => db.exec(create_table_sql())
    Some(sql_text) =>
      if sql_text.contains("version INTEGER PRIMARY KEY") {
        db.exec(
          "CREATE TABLE IF NOT EXISTS schema_migrations_v2 (\n" +
          "  version INTEGER NOT NULL,\n" +
          "  name TEXT NOT NULL PRIMARY KEY,\n" +
          "  applied_at TEXT NOT NULL\n" +
          ")",
        )
        db.exec(
          "INSERT OR IGNORE INTO schema_migrations_v2 (version, name, applied_at) " +
          "SELECT version, name, applied_at FROM schema_migrations",
        )
        db.exec("DROP TABLE schema_migrations")
        db.exec("ALTER TABLE schema_migrations_v2 RENAME TO schema_migrations")
      }
  }
}

///|
/// 确保迁移表存在，并返回已应用迁移的最大版本号（仅供 doctor 展示）。
pub fn current_version(db : Db) -> Int32 raise SqliteError {
  ensure_migrations_table(db)
  match
    db.query_int("SELECT COALESCE(MAX(version), 0) FROM schema_migrations") {
    Some(version) => version.to_int()
    None => 0
  }
}

///|
/// 某个迁移是否已应用（按 `name` 判重）。
fn is_applied(db : Db, name : String) -> Bool raise SqliteError {
  let sql = "SELECT COUNT(*) FROM schema_migrations WHERE name = '" +
    escape_sql_string(name) +
    "'"
  match db.query_int(sql) {
    Some(count) => count > 0L
    None => false
  }
}

///|
/// 应用所有尚未执行的迁移（按 `name` 判重，与 `version` 无关）；
/// 每个迁移单独事务，失败回滚且不记账。
pub fn migrate(
  db : Db,
  migrations : Array[Migration],
) -> Unit raise SqliteError {
  ensure_migrations_table(db)
  for migration in migrations {
    if migration.name == "" {
      raise sqlite_error("迁移 name 不能为空")
    }
    if is_applied(db, migration.name) {
      continue
    }
    db.begin()
    let applied_at = @env.now().to_string()
    let statement = "INSERT OR REPLACE INTO schema_migrations (version, name, applied_at) VALUES (" +
      migration.version.to_string() +
      ", '" +
      escape_sql_string(migration.name) +
      "', '" +
      applied_at +
      "')"
    try {
      db.exec(migration.sql)
      db.exec(statement)
      db.commit()
    } catch {
      error => {
        db.rollback() catch {
          _ => ()
        }
        raise error
      }
    }
  }
}
