///|
/// 记忆类型。
#derive(Eq)
pub(all) enum MemoryKind {
  Fact
  Preference
  Event
  Relationship
  Profile
}

///|
pub fn MemoryKind::to_string(self : MemoryKind) -> String {
  match self {
    Fact => "fact"
    Preference => "preference"
    Event => "event"
    Relationship => "relationship"
    Profile => "profile"
  }
}

///|
pub fn MemoryKind::from_string(value : String) -> MemoryKind raise MemoryError {
  match value {
    "fact" => Fact
    "preference" => Preference
    "event" => Event
    "relationship" => Relationship
    "profile" => Profile
    _ => raise memory_error("未知记忆类型：\{value}")
  }
}

///|
/// 可见性：这条记忆能出现在哪些场景。
///
/// - `Private`：只在私聊 / 世界（Agent 级）可见；
/// - `Group`：只在本群可见；
/// - `World`：世界事件，私聊可见。
/// - `Console`：控制台侧写入的记忆（spec §两层记忆模型 1 的来源标签），
///   与 `World` 一样在私聊和群里都可见。
#derive(Eq)
pub(all) enum Visibility {
  Private
  Group
  World
  Console
}

///|
pub fn Visibility::to_string(self : Visibility) -> String {
  match self {
    Private => "private"
    Group => "group"
    World => "world"
    Console => "console"
  }
}

///|
pub fn Visibility::from_string(value : String) -> Visibility raise MemoryError {
  match value {
    "private" => Private
    "group" => Group
    "world" => World
    "console" => Console
    _ => raise memory_error("未知可见性：\{value}")
  }
}

///|
/// 记忆模型错误。
pub(all) suberror MemoryError {
  MemoryError(message~ : String)
}

///|
fn memory_error(message : String) -> MemoryError {
  MemoryError::MemoryError(message~)
}

///|
/// 一条记忆（对应 `memories` 表一行）。
pub struct MemoryItem {
  id : Int64
  bucket_id : String
  kind : MemoryKind
  content : String
  source : String
  source_ref : String
  importance : Int32
  visibility : Visibility
  created_at : UInt64
  updated_at : UInt64
}

///|
pub fn MemoryItem::id(self : MemoryItem) -> Int64 {
  self.id
}

///|
pub fn MemoryItem::bucket_id(self : MemoryItem) -> String {
  self.bucket_id
}

///|
pub fn MemoryItem::kind(self : MemoryItem) -> MemoryKind {
  self.kind
}

///|
pub fn MemoryItem::content(self : MemoryItem) -> String {
  self.content
}

///|
pub fn MemoryItem::source(self : MemoryItem) -> String {
  self.source
}

///|
pub fn MemoryItem::source_ref(self : MemoryItem) -> String {
  self.source_ref
}

///|
pub fn MemoryItem::importance(self : MemoryItem) -> Int32 {
  self.importance
}

///|
pub fn MemoryItem::visibility(self : MemoryItem) -> Visibility {
  self.visibility
}

///|
pub fn MemoryItem::created_at(self : MemoryItem) -> UInt64 {
  self.created_at
}

///|
pub fn MemoryItem::updated_at(self : MemoryItem) -> UInt64 {
  self.updated_at
}

///|
fn row_to_item(row : @storage.Row) -> MemoryItem raise MemoryError {
  let kind = MemoryKind::from_string(row.get_text(2)) catch {
    _ => raise memory_error("记忆类型损坏：\{row.get_text(2)}")
  }
  let visibility = Visibility::from_string(row.get_text(7)) catch {
    _ => raise memory_error("可见性损坏：\{row.get_text(7)}")
  }
  {
    id: row.get_int(0),
    bucket_id: row.get_text(1),
    kind,
    content: row.get_text(3),
    source: row.get_text(4),
    source_ref: row.get_text(5),
    importance: row.get_int(6).to_int(),
    visibility,
    created_at: row.get_int(8).to_uint64(),
    updated_at: row.get_int(9).to_uint64(),
  }
}

///|
/// 写入一条记忆（同时写 FTS 索引），返回完整条目。
pub fn write_memory(
  db : @storage.Db,
  bucket : Bucket,
  kind : MemoryKind,
  content : String,
  source : String,
  visibility : Visibility,
  importance~ : Int32 = 50,
  source_ref~ : String = "",
) -> MemoryItem raise MemoryError {
  guard content != "" else { raise memory_error("记忆内容不能为空") }
  guard importance >= 0 && importance <= 100 else {
    raise memory_error("重要度必须在 0–100：\{importance}")
  }
  let now = @env.now()
  let sql = "INSERT INTO memories" +
    " (bucket_id, kind, content, source, source_ref, importance, visibility, created_at, updated_at, deleted_at)" +
    " VALUES ('" +
    escape_sql(bucket.id()) +
    "', '" +
    kind.to_string() +
    "', '" +
    escape_sql(content) +
    "', '" +
    escape_sql(source) +
    "', '" +
    escape_sql(source_ref) +
    "', " +
    importance.to_string() +
    ", '" +
    visibility.to_string() +
    "', " +
    now.to_string() +
    ", " +
    now.to_string() +
    ", NULL)"
  db.exec(sql) catch {
    @storage.SqliteError::SqliteError(message~) =>
      raise memory_error("写入记忆失败：\{message}")
    _ => raise memory_error("写入记忆失败")
  }
  let id = db.last_insert_rowid()
  let fts_sql = "INSERT INTO memories_fts (content, memory_id) VALUES ('" +
    escape_sql(content) +
    "', " +
    id.to_string() +
    ")"
  db.exec(fts_sql) catch {
    @storage.SqliteError::SqliteError(message~) =>
      raise memory_error("写入记忆索引失败：\{message}")
    _ => raise memory_error("写入记忆索引失败")
  }
  // 向量索引：失败不阻断写入（召回会退化成 FTS / 关键词）。
  index_embedding(db, id, content) catch {
    _ => ()
  }
  {
    id,
    bucket_id: bucket.id(),
    kind,
    content,
    source,
    source_ref,
    importance,
    visibility,
    created_at: now,
    updated_at: now,
  }
}

///|
/// 按 id 取记忆（含已软删除的，`deleted_at` 由调用方判断）。
pub fn get_memory(
  db : @storage.Db,
  id : Int64,
) -> MemoryItem? raise MemoryError {
  let sql = "SELECT id, bucket_id, kind, content, source, source_ref, importance," +
    " visibility, created_at, updated_at FROM memories WHERE id = " +
    id.to_string() +
    " LIMIT 1"
  let row = db.query_row(sql) catch {
    @storage.SqliteError::SqliteError(message~) =>
      raise memory_error("读取记忆失败：\{message}")
    _ => raise memory_error("读取记忆失败")
  }
  match row {
    Some(value) => Some(row_to_item(value))
    None => None
  }
}

///|
/// 软删除：标记 `deleted_at` 并移除 FTS 索引（审计仍可查）。
pub fn soft_delete_memory(
  db : @storage.Db,
  id : Int64,
) -> Unit raise MemoryError {
  let now = @env.now()
  db.exec(
    "UPDATE memories SET deleted_at = " +
    now.to_string() +
    ", updated_at = " +
    now.to_string() +
    " WHERE id = " +
    id.to_string(),
  ) catch {
    @storage.SqliteError::SqliteError(message~) =>
      raise memory_error("删除记忆失败：\{message}")
    _ => raise memory_error("删除记忆失败")
  }
  db.exec("DELETE FROM memories_fts WHERE memory_id = " + id.to_string()) catch {
    _ => ()
  }
}

///|
/// 列出桶内未删除的记忆（按重要度降序、创建时间降序）。
pub fn list_memories(
  db : @storage.Db,
  bucket_id : String,
  offset~ : Int32 = 0,
  limit~ : Int32 = 100,
) -> Array[MemoryItem] raise MemoryError {
  let sql = "SELECT id, bucket_id, kind, content, source, source_ref, importance," +
    " visibility, created_at, updated_at FROM memories" +
    " WHERE bucket_id = '" +
    escape_sql(bucket_id) +
    "' AND deleted_at IS NULL" +
    " ORDER BY importance DESC, created_at DESC" +
    " LIMIT " +
    limit.to_string() +
    " OFFSET " +
    offset.to_string()
  let rows = db.query_rows(sql) catch {
    @storage.SqliteError::SqliteError(message~) =>
      raise memory_error("列出记忆失败：\{message}")
    _ => raise memory_error("列出记忆失败")
  }
  let items : Array[MemoryItem] = []
  for row in rows {
    items.push(row_to_item(row))
  }
  items
}

///|
/// 统计桶内未删除的记忆条数。
pub fn count_memories(
  db : @storage.Db,
  bucket_id : String,
) -> Int64 raise MemoryError {
  let sql = "SELECT count(*) FROM memories WHERE bucket_id = '" +
    escape_sql(bucket_id) +
    "' AND deleted_at IS NULL"
  let value = db.query_int(sql) catch {
    @storage.SqliteError::SqliteError(message~) =>
      raise memory_error("统计记忆失败：\{message}")
    _ => raise memory_error("统计记忆失败")
  }
  match value {
    Some(count) => count
    None => 0L
  }
}
