///|
/// 写入并去重：桶内已有相似记忆（余弦 > 阈值）时合并（提升重要度、刷新时间），
/// 否则新增。
///
/// 相似度用 `hash_embedding` 计算；这是**近似**去重，宁可漏合并也不要误合并。
pub fn write_with_dedupe(
  db : @storage.Db,
  bucket : Bucket,
  kind : MemoryKind,
  content : String,
  source : String,
  visibility : Visibility,
  importance~ : Int32 = 50,
  source_ref~ : String = "",
  dedupe_threshold~ : Double = 0.9,
) -> MemoryItem raise MemoryError {
  let (item, _) = write_with_dedupe_ex(
    db, bucket, kind, content, source, visibility, importance~, source_ref~, dedupe_threshold~,
  )
  item
}

///|
/// `write_with_dedupe` 的带归属版本：返回 `(记忆, 是否合并进了已有记忆)`。
///
/// 写回流程要区分「新增」与「合并」——合并不该被当成新事实再上报一次。
pub fn write_with_dedupe_ex(
  db : @storage.Db,
  bucket : Bucket,
  kind : MemoryKind,
  content : String,
  source : String,
  visibility : Visibility,
  importance~ : Int32 = 50,
  source_ref~ : String = "",
  dedupe_threshold~ : Double = 0.9,
) -> (MemoryItem, Bool) raise MemoryError {
  let existing = list_memories(db, bucket.id(), limit=500) catch { _ => [] }
  let query_vector = hash_embedding(content)
  for item in existing {
    if item.kind() != kind {
      continue
    }
    let item_vector = hash_embedding(item.content())
    let similarity = cosine(query_vector, item_vector) catch { _ => 0.0 }
    if similarity >= dedupe_threshold {
      // 合并：重要度取较大值，刷新时间
      let merged_importance = if importance > item.importance() {
        importance
      } else {
        item.importance()
      }
      let now = @env.now()
      db.exec(
        "UPDATE memories SET importance = " +
        merged_importance.to_string() +
        ", updated_at = " +
        now.to_string() +
        " WHERE id = " +
        item.id().to_string(),
      ) catch {
        @storage.SqliteError::SqliteError(message~) =>
          raise memory_error("合并记忆失败：\{message}")
        _ => raise memory_error("合并记忆失败")
      }
      return (item, true)
    }
  }
  let created = write_memory(
    db,
    bucket,
    kind,
    content,
    source,
    visibility,
    importance~,
    source_ref~,
  )
  (created, false)
}

///|
/// 重要度衰减：把所有记忆的 `importance` 按「每 `days` 天衰减 `decay_rate`」下调，
/// 下限 `min_importance`。
///
/// 返回被调整的条数。定期任务（`scheduler`）每天调用一次。
pub fn decay_importance(
  db : @storage.Db,
  bucket_id : String,
  decay_rate~ : Double = 0.95,
  min_importance~ : Int32 = 10,
) -> Int32 raise MemoryError {
  guard decay_rate > 0.0 && decay_rate <= 1.0 else {
    raise memory_error("衰减率必须在 (0, 1]：\{decay_rate}")
  }
  let items = list_memories(db, bucket_id, limit=10_000) catch { _ => [] }
  let mut adjusted = 0
  for item in items {
    let next = (item.importance().to_double() * decay_rate).to_int()
    let clamped : Int32 = if next < min_importance {
      min_importance
    } else {
      next
    }
    if clamped != item.importance() {
      db.exec(
        "UPDATE memories SET importance = " +
        clamped.to_string() +
        " WHERE id = " +
        item.id().to_string(),
      ) catch {
        _ => ()
      }
      adjusted = adjusted + 1
    }
  }
  adjusted
}

///|
/// 彻底删除一条记忆（含 FTS 索引）；用于「遗忘」的最终清理。
///
/// 日常删除用 `soft_delete_memory`（保留审计）；这里是不可恢复的硬删。
pub fn purge_memory(db : @storage.Db, id : Int64) -> Unit raise MemoryError {
  db.exec("DELETE FROM memories_fts WHERE memory_id = " + id.to_string()) catch {
    _ => ()
  }
  db.exec("DELETE FROM memory_embeddings WHERE memory_id = " + id.to_string()) catch {
    _ => ()
  }
  db.exec("DELETE FROM memories WHERE id = " + id.to_string()) catch {
    @storage.SqliteError::SqliteError(message~) =>
      raise memory_error("硬删除记忆失败：\{message}")
    _ => raise memory_error("硬删除记忆失败")
  }
}
