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

///|
/// FTS5 能力探测：`memory` 模块依赖它做全文召回。
///
/// 项目 vendored 的 `sqlite3.c` amalgamation 里 FTS5 受
/// `#if !defined(SQLITE_CORE) || defined(SQLITE_ENABLE_FTS5)` 保护，
/// 默认 `SQLITE_CORE` 未定义，所以应可用。
async test "FTS5 虚拟表可创建与查询" {
  let dir = @fs.tmpdir(prefix="yanxin-fts5-")
  let path = dir + "/test.db"
  let db = @storage.Db::open(path)
  db.exec("CREATE VIRTUAL TABLE mem USING fts5(content, tokenize='trigram')")
  db.exec("INSERT INTO mem (content) VALUES ('研心是一个 Agent 基底')")
  db.exec("INSERT INTO mem (content) VALUES ('研志跑在研心上')")
  let count = db.query_int(
    "SELECT count(*) FROM mem WHERE mem MATCH '研心是'",
  )
  assert_eq(count, Some(1L))
  db.close()
}
