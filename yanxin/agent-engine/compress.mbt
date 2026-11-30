///|
/// 压缩记录错误。
pub(all) suberror CompressError {
  CompressError(message~ : String)
}

///|
fn compress_error(message : String) -> CompressError {
  CompressError::CompressError(message~)
}

///|
/// 一次上下文压缩记录（对应 `compressions` 表一行）。
///
/// `reverted` 为 true 表示这次压缩已被回滚（`reverted_at` 非空）；
/// 回滚**不删除**记录，保留审计。
pub struct Compression {
  id : Int64
  session_id : String
  from_seq : Int32
  to_seq : Int32
  summary : String
  tokens_before : Int32
  tokens_after : Int32
  reverted : Bool
}

///|
pub fn Compression::id(self : Compression) -> Int64 {
  self.id
}

///|
pub fn Compression::session_id(self : Compression) -> String {
  self.session_id
}

///|
pub fn Compression::from_seq(self : Compression) -> Int32 {
  self.from_seq
}

///|
pub fn Compression::to_seq(self : Compression) -> Int32 {
  self.to_seq
}

///|
pub fn Compression::summary(self : Compression) -> String {
  self.summary
}

///|
pub fn Compression::tokens_before(self : Compression) -> Int32 {
  self.tokens_before
}

///|
pub fn Compression::tokens_after(self : Compression) -> Int32 {
  self.tokens_after
}

///|
pub fn Compression::reverted(self : Compression) -> Bool {
  self.reverted
}

///|
/// 记录一次压缩：把 `[from_seq, to_seq]` 的旧对话摘要成 `summary`。
///
/// 调用方负责把摘要写回会话（作为一条 system 消息），本函数只落压缩记录。
pub fn Compression::record(
  db : @storage.Db,
  session_id : String,
  from_seq : Int32,
  to_seq : Int32,
  summary : String,
  tokens_before : Int32,
  tokens_after : Int32,
) -> Compression raise CompressError {
  guard from_seq <= to_seq else {
    raise compress_error("压缩区间非法：from_seq > to_seq")
  }
  let now = @env.now()
  let sql = "INSERT INTO compressions" +
    " (session_id, from_seq, to_seq, summary, tokens_before, tokens_after, created_at, reverted_at)" +
    " VALUES ('" +
    escape_sql(session_id) +
    "', " +
    from_seq.to_string() +
    ", " +
    to_seq.to_string() +
    ", '" +
    escape_sql(summary) +
    "', " +
    tokens_before.to_string() +
    ", " +
    tokens_after.to_string() +
    ", " +
    now.to_string() +
    ", NULL)"
  db.exec(sql) catch {
    @storage.SqliteError::SqliteError(message~) =>
      raise compress_error("写入压缩记录失败：\{message}")
    _ => raise compress_error("写入压缩记录失败")
  }
  let id = db.last_insert_rowid()
  {
    id,
    session_id,
    from_seq,
    to_seq,
    summary,
    tokens_before,
    tokens_after,
    reverted: false,
  }
}

///|
/// 列出某个会话的全部压缩记录（按 id 升序）。
pub fn Compression::list(
  db : @storage.Db,
  session_id : String,
) -> Array[Compression] raise CompressError {
  let sql = "SELECT id, session_id, from_seq, to_seq, summary, tokens_before, tokens_after," +
    " reverted_at FROM compressions WHERE session_id = '" +
    escape_sql(session_id) +
    "' ORDER BY id ASC"
  let rows = db.query_rows(sql) catch {
    @storage.SqliteError::SqliteError(message~) =>
      raise compress_error("读取压缩记录失败：\{message}")
    _ => raise compress_error("读取压缩记录失败")
  }
  let records : Array[Compression] = []
  for row in rows {
    records.push({
      id: row.get_int(0),
      session_id: row.get_text(1),
      from_seq: row.get_int(2).to_int(),
      to_seq: row.get_int(3).to_int(),
      summary: row.get_text(4),
      tokens_before: row.get_int(5).to_int(),
      tokens_after: row.get_int(6).to_int(),
      reverted: !row.is_null(7),
    })
  }
  records
}

///|
/// 回滚一次压缩：标记 `reverted_at`（不删除记录）。
///
/// 返回被回滚的摘要（调用方据此把原消息重新注入上下文）。
pub fn Compression::revert(
  db : @storage.Db,
  id : Int64,
) -> String raise CompressError {
  let sql = "SELECT summary, reverted_at FROM compressions WHERE id = " +
    id.to_string() +
    " LIMIT 1"
  let row = db.query_row(sql) catch {
    @storage.SqliteError::SqliteError(message~) =>
      raise compress_error("查询压缩记录失败：\{message}")
    _ => raise compress_error("查询压缩记录失败")
  }
  let summary = match row {
    Some(value) => {
      if !value.is_null(1) {
        raise compress_error("压缩记录 \{id} 已被回滚")
      }
      value.get_text(0)
    }
    None => raise compress_error("压缩记录不存在：\{id}")
  }
  let now = @env.now()
  db.exec(
    "UPDATE compressions SET reverted_at = " +
    now.to_string() +
    " WHERE id = " +
    id.to_string(),
  ) catch {
    @storage.SqliteError::SqliteError(message~) =>
      raise compress_error("回滚压缩失败：\{message}")
    _ => raise compress_error("回滚压缩失败")
  }
  summary
}
