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
