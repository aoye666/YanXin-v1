///|
async test "迁移按版本应用且幂等" {
  let dir = @fs.tmpdir(prefix="yanxin-migrate-")
  let path = dir + "/test.db"
  let db = @storage.Db::open(path)
  let migrations = [
    @storage.Migration::new(
      1, "create users", "CREATE TABLE users (id INTEGER PRIMARY KEY, name TEXT NOT NULL)",
    ),
    @storage.Migration::new(
      2, "create notes", "CREATE TABLE notes (id INTEGER PRIMARY KEY, body TEXT NOT NULL)",
    ),
  ]
  @storage.migrate(db, migrations)
  assert_eq(@storage.current_version(db), 2)
  @storage.migrate(db, migrations)
  assert_eq(@storage.current_version(db), 2)
  db.exec("INSERT INTO users (name) VALUES ('a')")
  assert_eq(db.query_int("SELECT count(*) FROM users"), Some(1L))
  db.close()
  @fs.rmdir(dir, recursive=true)
}

///|
async test "坏迁移回滚且不记账" {
  let dir = @fs.tmpdir(prefix="yanxin-migrate-bad-")
  let path = dir + "/test.db"
  let db = @storage.Db::open(path)
  let migrations = [
    @storage.Migration::new(1, "ok", "CREATE TABLE ok (id INTEGER PRIMARY KEY)"),
    @storage.Migration::new(2, "bad", "NOT VALID SQL"),
  ]
  try {
    @storage.migrate(db, migrations)
    fail("expected SqliteError")
  } catch {
    @storage.SqliteError::SqliteError(_) => ()
    _ => fail("unexpected error")
  }
  assert_eq(@storage.current_version(db), 1)
  assert_eq(db.query_int("SELECT count(*) FROM ok"), Some(0L))
  db.close()
  @fs.rmdir(dir, recursive=true)
}

///|
/// 回归：不同模块的迁移都从 version = 1 开始，必须各自应用。
///
/// 旧实现按「`version <= current` 跳过」判重，第二个模块的迁移会被整条跳过；
/// 实测先跑 gateway（usage）再起 console 时 `admin_users` 表不存在，
/// 控制台登录必然失败。
async test "多个模块的 version=1 迁移都生效（按 name 判重）" {
  let dir = @fs.tmpdir(prefix="yanxin-migrate-multi-")
  let path = dir + "/test.db"
  let db = @storage.Db::open(path)
  @storage.migrate(db, [
    @storage.Migration::new(
      1, "module_a_init", "CREATE TABLE table_a (id INTEGER PRIMARY KEY)",
    ),
  ])
  @storage.migrate(db, [
    @storage.Migration::new(
      1, "module_b_init", "CREATE TABLE table_b (id INTEGER PRIMARY KEY)",
    ),
  ])
  // 两张表都必须存在
  assert_eq(db.query_int("SELECT count(*) FROM table_a"), Some(0L))
  assert_eq(db.query_int("SELECT count(*) FROM table_b"), Some(0L))
  // 重复应用仍然幂等
  @storage.migrate(db, [
    @storage.Migration::new(
      1, "module_a_init", "CREATE TABLE table_a (id INTEGER PRIMARY KEY)",
    ),
  ])
  assert_eq(db.query_int("SELECT count(*) FROM schema_migrations"), Some(2L))
  db.close()
  @fs.rmdir(dir, recursive=true)
}

///|
/// 回归：旧库（`version` 主键的 schema_migrations）升级到新表结构后不丢记录。
async test "旧版迁移表就地升级且保留已应用记录" {
  let dir = @fs.tmpdir(prefix="yanxin-migrate-legacy-")
  let path = dir + "/legacy.db"
  let db = @storage.Db::open(path)
  db.exec(
    "CREATE TABLE schema_migrations (\n" +
    "  version INTEGER PRIMARY KEY,\n" +
    "  name TEXT NOT NULL,\n" +
    "  applied_at TEXT NOT NULL\n" +
    ")",
  )
  db.exec(
    "INSERT INTO schema_migrations (version, name, applied_at) VALUES (1, 'console_init', '0')",
  )
  db.exec("CREATE TABLE admin_users (username TEXT PRIMARY KEY)")
  // 已应用过的迁移不再重复执行（重复执行会因表已存在而报错）
  @storage.migrate(db, [
    @storage.Migration::new(
      1, "console_init", "CREATE TABLE admin_users (username TEXT PRIMARY KEY)",
    ),
  ])
  assert_eq(db.query_int("SELECT count(*) FROM schema_migrations"), Some(1L))
  // 新迁移可以继续追加
  @storage.migrate(db, [
    @storage.Migration::new(
      2, "add_table", "CREATE TABLE added (id INTEGER PRIMARY KEY)",
    ),
  ])
  assert_eq(db.query_int("SELECT count(*) FROM added"), Some(0L))
  assert_eq(db.query_int("SELECT count(*) FROM schema_migrations"), Some(2L))
  db.close()
  @fs.rmdir(dir, recursive=true)
}
