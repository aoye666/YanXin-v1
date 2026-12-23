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
/// Markdown 段落标题 → 记忆类型（宽松匹配；认不出就当 `fact`）。
fn kind_from_section(title : String) -> MemoryKind {
  if title.contains("偏好") || title.contains("preference") || title.contains("喜好") {
    return Preference
  }
  if title.contains("事件") || title.contains("event") {
    return Event
  }
  if title.contains("关系") || title.contains("relationship") {
    return Relationship
  }
  if title.contains("档案") || title.contains("成员") || title.contains("profile") {
    return Profile
  }
  Fact
}

///|
/// 从 ReMe 导出的 Markdown 导入记忆。
///
/// 约定（宽松解析，写进 README 的那种最小格式）：
/// - `- 内容` / `* 内容` 开头的行是一条记忆；
/// - 行首可带类型前缀：`- [preference] 用户喜欢猫`（括号前缀优先于段落）；
/// - `## 偏好` / `## 事件` / `## 档案` / `## 关系` / `## 事实` 段落下的条目
///   继承这个类型；
/// - 其它行（`#` 标题、空行、代码块围栏）忽略。
///
/// 返回成功导入的条数，并在 `memory_imports` 记一条批次（与 JSON 导入一致）。
pub fn import_reme_markdown(
  db : @storage.Db,
  bucket : Bucket,
  markdown : String,
  source~ : String = "reme",
) -> Int32 raise MemoryError {
  let mut section_kind = Fact
  let mut count = 0
  // 代码块里的 `- 内容` 是示例，不是记忆：围栏要成对跳过。
  // 只跳过围栏行本身会把围栏内的内容当记忆导进去（测试 `M5：ReMe Markdown 导入`
  // 就抓到过这个：4 条真记忆导成了 5 条）。
  let mut in_fence = false
  for raw_line in markdown.split("\n") {
    let line = raw_line.trim().to_owned()
    if line.starts_with("```") {
      in_fence = !in_fence
      continue
    }
    if in_fence || line == "" {
      continue
    }
    if line.starts_with("##") {
      section_kind = kind_from_section(line)
      continue
    }
    if line.starts_with("#") {
      continue
    }
    let body = match line.strip_prefix("- ") {
      Some(value) => value
      None =>
        match line.strip_prefix("* ") {
          Some(value) => value
          None => continue
        }
    }
    let mut kind = section_kind
    let mut content = body.trim().to_owned()
    if content.starts_with("[") {
      match content.find("]") {
        Some(index) => {
          let tag = content.substring(start=1, end=index).trim().to_owned()
          kind = MemoryKind::from_string(tag) catch { _ => section_kind }
          content = content.substring(start=index + 1).trim().to_owned()
        }
        None => ()
      }
    }
    if content.length() < 2 {
      continue
    }
    let _ = write_memory(
      db,
      bucket,
      kind,
      content,
      source,
      Private,
      source_ref="reme:markdown",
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
    ", 'markdown')",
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
