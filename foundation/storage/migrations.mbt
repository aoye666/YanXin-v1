///|
/// 一个数据库迁移。version 必须单调递增；name 用于审计/诊断。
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
/// 确保迁移表存在，并返回当前 schema 版本。
pub fn current_version(db : Db) -> Int32 raise SqliteError {
  db.exec(
    "CREATE TABLE IF NOT EXISTS schema_migrations (\n" +
    "  version INTEGER PRIMARY KEY,\n" +
    "  name TEXT NOT NULL,\n" +
    "  applied_at TEXT NOT NULL\n" +
    ")",
  )
  match
    db.query_int("SELECT COALESCE(MAX(version), 0) FROM schema_migrations") {
    Some(version) => version.to_int()
    None => 0
  }
}

///|
/// 按 version 升序应用所有未执行的迁移；每个迁移单独事务，失败回滚。
pub fn migrate(
  db : Db,
  migrations : Array[Migration],
) -> Unit raise SqliteError {
  let mut expected = 1
  for migration in migrations {
    if migration.version != expected {
      raise sqlite_error(
        "迁移版本不连续：期望 \{expected}，实际 \{migration.version}",
      )
    }
    expected = expected + 1
  }
  let mut current = current_version(db)
  for migration in migrations {
    if migration.version <= current {
      continue
    }
    db.begin()
    let applied_at = @env.now().to_string()
    let statement = "INSERT INTO schema_migrations (version, name, applied_at) VALUES (" +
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
      current = migration.version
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
