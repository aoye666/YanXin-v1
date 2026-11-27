///|
async test "SQLite 打开、执行、查询与事务" {
  let dir = @fs.tmpdir(prefix="yanxin-sqlite-")
  let path = dir + "/test.db"
  let db = @storage.Db::open(path)
  db.exec("CREATE TABLE t (id INTEGER PRIMARY KEY, name TEXT)")
  db.exec("INSERT INTO t (name) VALUES ('a'), ('b')")
  assert_eq(db.query_int("SELECT count(*) FROM t"), Some(2L))
  assert_eq(db.query_text("SELECT name FROM t WHERE id = 1"), Some("a"))
  db.begin()
  db.exec("INSERT INTO t (name) VALUES ('c')")
  db.rollback()
  assert_eq(db.query_int("SELECT count(*) FROM t"), Some(2L))
  db.begin()
  db.exec("INSERT INTO t (name) VALUES ('c')")
  db.commit()
  assert_eq(db.query_int("SELECT count(*) FROM t"), Some(3L))
  let journal = db.query_text("PRAGMA journal_mode=WAL")
  assert_eq(journal, Some("wal"))
  db.close()
  @fs.rmdir(dir, recursive=true)
}

///|
async test "SQLite 错误带消息" {
  let dir = @fs.tmpdir(prefix="yanxin-sqlite-err-")
  let path = dir + "/test.db"
  let db = @storage.Db::open(path)
  try {
    db.exec("NOT VALID SQL")
    fail("expected SqliteError")
  } catch {
    @storage.SqliteError::SqliteError(message~) =>
      assert_true(message.length() > 0)
    _ => fail("unexpected error")
  }
  db.close()
  @fs.rmdir(dir, recursive=true)
}
