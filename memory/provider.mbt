///|
/// 记忆后端 trait（**可插拔**）。
///
/// 默认实现是 `SqliteMemoryBackend`（核心内置、零外部依赖）；
/// ReMe / 向量库 / 远程服务通过实现这个 trait 替换。
///
/// 插件通过 `plugin-system` 的 manifest 声明 `memory.read` / `memory.write`
/// 权限后才能注册自己的 backend。
pub trait MemoryBackend {
  /// 召回：在桶内按查询返回条目。
  fn recall(self : Self, bucket : Bucket, query : String, limit : Int32) -> Array[
    MemoryItem,
  ] raise MemoryError

  /// 写入一条记忆。
  fn write(
    self : Self,
    bucket : Bucket,
    kind : MemoryKind,
    content : String,
    source : String,
    visibility : Visibility,
    importance~ : Int32,
  ) -> MemoryItem raise MemoryError

  /// 遗忘（软删）。
  fn forget(self : Self, id : Int64) -> Unit raise MemoryError

  /// 列出桶内记忆（分页）。
  fn list(self : Self, bucket_id : String, offset : Int32, limit : Int32) -> Array[
    MemoryItem,
  ] raise MemoryError
}

///|
/// 默认实现：SQLite。
pub struct SqliteMemoryBackend {
  db : @storage.Db
}

///|
pub fn SqliteMemoryBackend::new(db : @storage.Db) -> SqliteMemoryBackend {
  { db, }
}

///|
impl MemoryBackend for SqliteMemoryBackend with fn recall(
  self,
  bucket,
  query,
  limit,
) {
  let hits = recall(
    self.db,
    RecallRequest::new(bucket, Direct, query).with_limit(limit),
  ) catch {
    e => raise e
  }
  let items : Array[MemoryItem] = []
  for hit in hits {
    items.push(hit.item)
  }
  items
}

///|
impl MemoryBackend for SqliteMemoryBackend with fn write(
  self,
  bucket,
  kind,
  content,
  source,
  visibility,
  importance~,
) {
  write_memory(self.db, bucket, kind, content, source, visibility, importance~) catch {
    e => raise e
  }
}

///|
impl MemoryBackend for SqliteMemoryBackend with fn forget(self, id) {
  soft_delete_memory(self.db, id) catch {
    e => raise e
  }
}

///|
impl MemoryBackend for SqliteMemoryBackend with fn list(
  self,
  bucket_id,
  offset,
  limit,
) {
  list_memories(self.db, bucket_id, offset~, limit~) catch {
    e => raise e
  }
}
