///|
/// SQLite 错误。
pub(all) suberror SqliteError {
  SqliteError(message~ : String)
}

///|
pub fn sqlite_error(message : String) -> SqliteError {
  SqliteError::SqliteError(message~)
}

///|
#external
pub type SqliteDb

///|
#external
pub type SqliteStmt

///|
#borrow(path)
extern "C" fn sqlite_open(
  path : Bytes,
  path_len : Int32,
  flags : Int32,
) -> SqliteDb = "moonbit_sqlite_open"

///|
extern "C" fn sqlite_db_ok(db : SqliteDb) -> Bool = "moonbit_sqlite_db_ok"

///|
extern "C" fn sqlite_close(db : SqliteDb) -> Unit = "moonbit_sqlite_close"

///|
extern "C" fn sqlite_errmsg(db : SqliteDb) -> Bytes = "moonbit_sqlite_errmsg"

///|
#borrow(sql)
extern "C" fn sqlite_exec(db : SqliteDb, sql : Bytes, sql_len : Int32) -> Int32 = "moonbit_sqlite_exec"

///|
#borrow(sql)
extern "C" fn sqlite_prepare(
  db : SqliteDb,
  sql : Bytes,
  sql_len : Int32,
) -> SqliteStmt = "moonbit_sqlite_prepare"

///|
extern "C" fn sqlite_stmt_ok(stmt : SqliteStmt) -> Bool = "moonbit_sqlite_stmt_ok"

///|
extern "C" fn sqlite_step(stmt : SqliteStmt) -> Int32 = "moonbit_sqlite_step"

///|
pub extern "C" fn sqlite_column_count(stmt : SqliteStmt) -> Int32 = "moonbit_sqlite_column_count"

///|
pub extern "C" fn sqlite_column_type(stmt : SqliteStmt, index : Int32) -> Int32 = "moonbit_sqlite_column_type"

///|
extern "C" fn sqlite_column_int64(stmt : SqliteStmt, index : Int32) -> Int64 = "moonbit_sqlite_column_int64"

///|
pub extern "C" fn sqlite_column_double(
  stmt : SqliteStmt,
  index : Int32,
) -> Double = "moonbit_sqlite_column_double"

///|
extern "C" fn sqlite_column_text(stmt : SqliteStmt, index : Int32) -> Bytes = "moonbit_sqlite_column_text"

///|
extern "C" fn sqlite_finalize(stmt : SqliteStmt) -> Unit = "moonbit_sqlite_finalize"

///|
extern "C" fn sqlite_last_insert_rowid(db : SqliteDb) -> Int64 = "moonbit_sqlite_last_insert_rowid"

///|
extern "C" fn sqlite_changes(db : SqliteDb) -> Int32 = "moonbit_sqlite_changes"

///|
pub struct Db {
  handle : SqliteDb
  mut closed : Bool
}

///|
/// 打开或创建 SQLite 数据库。默认 READWRITE | CREATE。
pub fn Db::open(path : String) -> Db raise SqliteError {
  let bytes = @utf8.encode(path)
  let handle = sqlite_open(bytes, bytes.length(), 6)
  if !sqlite_db_ok(handle) {
    let message = @utf8.decode(sqlite_errmsg(handle)) catch {
      _ => "sqlite open failed"
    }
    sqlite_close(handle)
    raise sqlite_error(message)
  }
  { handle, closed: false, }
}

///|
pub fn Db::close(self : Db) -> Unit {
  if !self.closed {
    sqlite_close(self.handle)
    self.closed = true
  }
}

///|
pub fn Db::exec(self : Db, sql : String) -> Unit raise SqliteError {
  let bytes = @utf8.encode(sql)
  let rc = sqlite_exec(self.handle, bytes, bytes.length())
  if rc != 0 {
    let message = @utf8.decode(sqlite_errmsg(self.handle)) catch {
      _ => "sqlite exec failed"
    }
    raise sqlite_error(message)
  }
}

///|
pub fn Db::query_int(self : Db, sql : String) -> Int64? raise SqliteError {
  let bytes = @utf8.encode(sql)
  let stmt = sqlite_prepare(self.handle, bytes, bytes.length())
  if !sqlite_stmt_ok(stmt) {
    let message = @utf8.decode(sqlite_errmsg(self.handle)) catch {
      _ => "sqlite prepare failed"
    }
    sqlite_finalize(stmt)
    raise sqlite_error(message)
  }
  let rc = sqlite_step(stmt)
  let result = if rc == 100 { Some(sqlite_column_int64(stmt, 0)) } else { None }
  if rc != 100 && rc != 101 {
    let message = @utf8.decode(sqlite_errmsg(self.handle)) catch {
      _ => "sqlite step failed"
    }
    sqlite_finalize(stmt)
    raise sqlite_error(message)
  }
  sqlite_finalize(stmt)
  result
}

///|
pub fn Db::query_text(self : Db, sql : String) -> String? raise SqliteError {
  let bytes = @utf8.encode(sql)
  let stmt = sqlite_prepare(self.handle, bytes, bytes.length())
  if !sqlite_stmt_ok(stmt) {
    let message = @utf8.decode(sqlite_errmsg(self.handle)) catch {
      _ => "sqlite prepare failed"
    }
    sqlite_finalize(stmt)
    raise sqlite_error(message)
  }
  let rc = sqlite_step(stmt)
  let result = if rc == 100 {
    let data = sqlite_column_text(stmt, 0)
    Some(@utf8.decode(data) catch { _ => "" })
  } else {
    None
  }
  if rc != 100 && rc != 101 {
    let message = @utf8.decode(sqlite_errmsg(self.handle)) catch {
      _ => "sqlite step failed"
    }
    sqlite_finalize(stmt)
    raise sqlite_error(message)
  }
  sqlite_finalize(stmt)
  result
}

///|
pub fn Db::begin(self : Db) -> Unit raise SqliteError {
  self.exec("BEGIN IMMEDIATE")
}

///|
pub fn Db::commit(self : Db) -> Unit raise SqliteError {
  self.exec("COMMIT")
}

///|
pub fn Db::rollback(self : Db) -> Unit raise SqliteError {
  self.exec("ROLLBACK")
}

///|
pub fn Db::last_insert_rowid(self : Db) -> Int64 {
  sqlite_last_insert_rowid(self.handle)
}

///|
pub fn Db::changes(self : Db) -> Int32 {
  sqlite_changes(self.handle)
}

///|
/// 一行查询结果：按列索引取整数/文本。
pub struct Row {
  values : Array[Json]
}

///|
pub fn Row::get_int(self : Row, index : Int32) -> Int64 {
  match self.values.get(index) {
    Some(Number(value, ..)) => value.to_int64()
    Some(String(text)) => @string.parse_int64(text) catch { _ => 0L }
    _ => 0L
  }
}

///|
pub fn Row::get_text(self : Row, index : Int32) -> String {
  match self.values.get(index) {
    Some(String(text)) => text
    Some(Number(value, ..)) => value.to_string()
    _ => ""
  }
}

///|
pub fn Row::is_null(self : Row, index : Int32) -> Bool {
  match self.values.get(index) {
    Some(Null) => true
    None => true
    _ => false
  }
}

///|
/// 执行查询并返回首行；无行返回 None。数值列统一转成 `Number`。
pub fn Db::query_row(self : Db, sql : String) -> Row? raise SqliteError {
  let bytes = @utf8.encode(sql)
  let stmt = sqlite_prepare(self.handle, bytes, bytes.length())
  if !sqlite_stmt_ok(stmt) {
    let message = @utf8.decode(sqlite_errmsg(self.handle)) catch {
      _ => "sqlite prepare failed"
    }
    sqlite_finalize(stmt)
    raise sqlite_error(message)
  }
  let rc = sqlite_step(stmt)
  if rc == 101 {
    sqlite_finalize(stmt)
    return None
  }
  if rc != 100 {
    let message = @utf8.decode(sqlite_errmsg(self.handle)) catch {
      _ => "sqlite step failed"
    }
    sqlite_finalize(stmt)
    raise sqlite_error(message)
  }
  let count = sqlite_column_count(stmt)
  let values : Array[Json] = []
  for i in 0..<count {
    let kind = sqlite_column_type(stmt, i)
    // SQLITE_INTEGER = 1, SQLITE_FLOAT = 2, SQLITE_TEXT = 3, SQLITE_NULL = 5
    if kind == 1 || kind == 2 {
      values.push(Json::number(sqlite_column_double(stmt, i)))
    } else if kind == 3 {
      let text = @utf8.decode(sqlite_column_text(stmt, i)) catch { _ => "" }
      values.push(Json::string(text))
    } else {
      values.push(Json::null())
    }
  }
  sqlite_finalize(stmt)
  Some({ values, })
}

///|
/// 执行查询并返回所有行（按结果集顺序）。数值列统一转成 `Number`。
pub fn Db::query_rows(self : Db, sql : String) -> Array[Row] raise SqliteError {
  let bytes = @utf8.encode(sql)
  let stmt = sqlite_prepare(self.handle, bytes, bytes.length())
  if !sqlite_stmt_ok(stmt) {
    let message = @utf8.decode(sqlite_errmsg(self.handle)) catch {
      _ => "sqlite prepare failed"
    }
    sqlite_finalize(stmt)
    raise sqlite_error(message)
  }
  let rows : Array[Row] = []
  for ;; {
    let rc = sqlite_step(stmt)
    if rc == 101 {
      break
    }
    if rc != 100 {
      let message = @utf8.decode(sqlite_errmsg(self.handle)) catch {
        _ => "sqlite step failed"
      }
      sqlite_finalize(stmt)
      raise sqlite_error(message)
    }
    let count = sqlite_column_count(stmt)
    let values : Array[Json] = []
    for i in 0..<count {
      let kind = sqlite_column_type(stmt, i)
      // SQLITE_INTEGER = 1, SQLITE_FLOAT = 2, SQLITE_TEXT = 3, SQLITE_NULL = 5
      if kind == 1 || kind == 2 {
        values.push(Json::number(sqlite_column_double(stmt, i)))
      } else if kind == 3 {
        let text = @utf8.decode(sqlite_column_text(stmt, i)) catch { _ => "" }
        values.push(Json::string(text))
      } else {
        values.push(Json::null())
      }
    }
    rows.push({ values, })
  }
  sqlite_finalize(stmt)
  rows
}
