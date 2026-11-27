///|
/// 从 ReMe 导出的 JSON 导入记忆。
///
/// 支持两种形状：
///   1. 数组：`[{"content": "...", "kind": "fact", "importance": 80}]`
///   2. 对象：`{"memories": [ ... ]}`
///
/// 字段缺省：
///   - `kind` 默认 `fact`
///   - `importance` 默认 50
///   - `source` 默认 `reme`
///
/// 幂等：导入记录写 `memory_imports`；重复导入同一份数据不会报错（只是新增，
/// 去重靠调用方决定是否先清空）。
pub fn import_reme_json(
  db : @storage.Db,
  bucket : Bucket,
  json_text : String,
  source~ : String = "reme",
) -> Int32 raise MemoryError {
  let value = @json.parse(json_text) catch {
    _ => raise memory_error("ReMe 导入：JSON 解析失败")
  }
  let entries : Array[Json] = match value {
    Array(items) => items
    Object(map) =>
      match map.get("memories") {
        Some(Array(items)) => items
        _ => raise memory_error("ReMe 导入：缺少 memories 字段")
      }
    _ => raise memory_error("ReMe 导入：顶层必须是数组或对象")
  }
  let mut count = 0
  for entry in entries {
    let fields = match entry {
      Object(map) => map
      _ => continue
    }
    let content = match fields.get("content") {
      Some(String(text)) => text
      _ => ""
    }
    if content == "" {
      continue
    }
    let kind = match fields.get("kind") {
      Some(String(text)) => MemoryKind::from_string(text) catch { _ => Fact }
      _ => Fact
    }
    let importance = match fields.get("importance") {
      Some(Number(value, ..)) => value.to_int()
      _ => 50
    }
    let clamped = if importance < 0 {
      0
    } else if importance > 100 {
      100
    } else {
      importance
    }
    // 导入的记忆可见性按来源给：reme 默认当私聊记忆
    let _ = write_memory(
      db,
      bucket,
      kind,
      content,
      source,
      Private,
      importance=clamped,
      source_ref=source,
    ) catch {
      _ => continue
    }
    count = count + 1
  }
  let now = @env.now()
  db.exec(
    "INSERT INTO memory_imports (source, imported_at, count, note)" +
    " VALUES ('" +
    escape_sql(source) +
    "', " +
    now.to_string() +
    ", " +
    count.to_string() +
    ", '')",
  ) catch {
    _ => ()
  }
  count
}

///|
/// 列出导入批次（审计用）。
pub fn list_imports(
  db : @storage.Db,
) -> Array[(String, UInt64, Int32)] raise MemoryError {
  let rows = db.query_rows(
    "SELECT source, imported_at, count FROM memory_imports ORDER BY id ASC",
  ) catch {
    @storage.SqliteError::SqliteError(message~) =>
      raise memory_error("读取导入记录失败：\{message}")
    _ => raise memory_error("读取导入记录失败")
  }
  let result : Array[(String, UInt64, Int32)] = []
  for row in rows {
    result.push(
      (row.get_text(0), row.get_int(1).to_uint64(), row.get_int(2).to_int()),
    )
  }
  result
}
