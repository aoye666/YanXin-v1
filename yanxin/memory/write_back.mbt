///|
/// 抽取出来的事实（写回前）。
pub struct ExtractedFact {
  kind : MemoryKind
  content : String
  importance : Int32
}

///|
pub fn ExtractedFact::kind(self : ExtractedFact) -> MemoryKind {
  self.kind
}

///|
pub fn ExtractedFact::content(self : ExtractedFact) -> String {
  self.content
}

///|
pub fn ExtractedFact::importance(self : ExtractedFact) -> Int32 {
  self.importance
}

///|
/// 明确记忆指令（用户要求「记住」）的句式。
let remember_markers : Array[String] = ["记住", "别忘了", "记一下"]

///|
/// 偏好句式。
let preference_markers : Array[String] = [
  "我喜欢", "我讨厌", "我习惯", "我偏好", "我不喜欢",
]

///|
/// 身份句式。
let profile_markers : Array[String] = [
  "我叫", "我的名字是", "我是", "叫我",
]

///|
/// 是否包含任一标记。
fn contains_any(text : String, markers : Array[String]) -> Bool {
  for marker in markers {
    if text.contains(marker) {
      return true
    }
  }
  false
}

///|
/// 从一条用户消息里抽取值得记的事实（规则，**保守**）。
///
/// 只抽明确句式：
/// - 「记住 / 别忘了 / 记一下 …」→ `fact`（重要度 90）
/// - 「我喜欢 / 我讨厌 / 我习惯 …」→ `preference`（重要度 70）
/// - 「我叫 / 我的名字是 / 叫我 …」→ `profile`（重要度 90）
/// - 含「昨天 / 今天 / 刚才」且长度 > 10 → `event`（重要度 40）
///
/// 抽不出来就返回空数组——**宁可少记，不要记错**。
pub fn extract_facts(text : String) -> Array[ExtractedFact] {
  let facts : Array[ExtractedFact] = []
  let trimmed = text.trim().to_owned()
  guard trimmed.length() >= 2 else { return facts }
  if contains_any(trimmed, remember_markers) {
    facts.push({ kind: Fact, content: trimmed, importance: 90, })
  }
  if contains_any(trimmed, preference_markers) {
    facts.push({ kind: Preference, content: trimmed, importance: 70, })
  }
  if contains_any(trimmed, profile_markers) {
    facts.push({ kind: Profile, content: trimmed, importance: 90, })
  }
  if trimmed.length() > 10 &&
    (
      trimmed.contains("昨天") ||
      trimmed.contains("今天") ||
      trimmed.contains("刚才")
    ) {
    facts.push({ kind: Event, content: trimmed, importance: 40, })
  }
  facts
}

///|
/// 一轮对话（「用户消息 + 助手回复」）里值得记的事实。
///
/// 规则抽取是**以用户口吻**写的（「我喜欢 / 我叫 …」都是用户说的）：
/// - 用户消息：全规则；
/// - 助手回复：只认明确的「记住 / 别忘了 / 记一下」，且用户消息已经给出
///   `fact` 时不再重复记（助手那句多半只是复述）。
///
/// 助手自己生成的话不该被当成用户事实存进去——宁可少记，不要记错。
pub fn extract_turn_facts(
  user_text : String,
  assistant_text : String,
) -> Array[ExtractedFact] {
  let facts = extract_facts(user_text)
  let mut user_has_fact = false
  for fact in facts {
    if fact.kind is Fact {
      user_has_fact = true
    }
  }
  if !user_has_fact && assistant_text != "" {
    for fact in extract_facts(assistant_text) {
      if fact.kind is Fact {
        facts.push(fact)
      }
    }
  }
  facts
}

///|
/// 一轮对话写回的结果。
///
/// 写回失败**不抛错**（不阻塞对话）：失败条数与原因收在 `failed` / `errors`。
pub struct WriteBackResult {
  /// 新增条数。
  written : Int32
  /// 与已有记忆去重合并的条数（不算新增）。
  merged : Int32
  /// 失败条数。
  failed : Int32
  /// 每条失败一句原因。
  errors : Array[String]
}

///|
pub fn WriteBackResult::written(self : WriteBackResult) -> Int32 {
  self.written
}

///|
pub fn WriteBackResult::merged(self : WriteBackResult) -> Int32 {
  self.merged
}

///|
pub fn WriteBackResult::failed(self : WriteBackResult) -> Int32 {
  self.failed
}

///|
pub fn WriteBackResult::errors(self : WriteBackResult) -> Array[String] {
  self.errors
}

///|
/// 落一条抽取出的事实（去重 + 失败收集），返回 `(新增?, 合并?, 错误?)`。
fn persist_fact(
  db : @storage.Db,
  bucket : Bucket,
  fact : ExtractedFact,
  source : String,
  visibility : Visibility,
  source_ref : String,
  dedupe_threshold : Double,
) -> (Bool, Bool, String?) {
  let outcome : Result[(Bool, Bool), Error] = try {
    let (_, merged) = write_with_dedupe_ex(
      db,
      bucket,
      fact.kind,
      fact.content,
      source,
      visibility,
      importance=fact.importance,
      source_ref~,
      dedupe_threshold~,
    )
    Ok((!merged, merged))
  } catch {
    err => Err(err)
  }
  match outcome {
    Ok((created, merged)) => (created, merged, None)
    Err(err) => (false, false, Some(describe_memory_error(err)))
  }
}

///|
/// 把记忆模块的错误转成一句可读的话。
fn describe_memory_error(err : Error) -> String {
  match err {
    MemoryError::MemoryError(message~) => message
    EmbeddingError::EmbeddingError(message~) => message
    BucketError::BucketError(message~) => message
    @storage.SqliteError::SqliteError(message~) => message
    _ => "\{err}"
  }
}

///|
/// 写回一轮对话：抽取事实并落库（带去重）。
///
/// - `source`：来源标签（`private` / `group` / `console` / `tool` …）；
/// - `source_ref`：真实来源引用（如 `session:<id>#seq`），用于溯源；
/// - 失败不抛错，收进 `WriteBackResult`。
pub fn write_back_turn(
  db : @storage.Db,
  bucket : Bucket,
  source : String,
  visibility : Visibility,
  user_text : String,
  assistant_text~ : String = "",
  source_ref~ : String = "",
  dedupe_threshold~ : Double = 0.9,
) -> WriteBackResult {
  let facts = extract_turn_facts(user_text, assistant_text)
  let mut written = 0
  let mut merged = 0
  let mut failed = 0
  let errors : Array[String] = []
  for fact in facts {
    let (created, was_merged, error) = persist_fact(
      db, bucket, fact, source, visibility, source_ref, dedupe_threshold,
    )
    if created {
      written = written + 1
    }
    if was_merged {
      merged = merged + 1
    }
    match error {
      Some(message) => {
        failed = failed + 1
        errors.push(message)
      }
      None => ()
    }
  }
  { written, merged, failed, errors }
}

///|
/// 写回：从一条用户消息里抽取事实并落库（带去重）。
///
/// 返回成功处理的条数（新增 + 去重合并）；写回失败**不抛错**，避免阻塞对话。
/// 需要区分「新增 / 合并 / 失败」时用 `write_back_turn`。
pub fn write_back_message(
  db : @storage.Db,
  bucket : Bucket,
  source : String,
  visibility : Visibility,
  text : String,
  dedupe_threshold~ : Double = 0.9,
) -> Int32 {
  let facts = extract_facts(text)
  let mut handled = 0
  for fact in facts {
    let (created, merged, _) = persist_fact(
      db, bucket, fact, source, visibility, "", dedupe_threshold,
    )
    if created || merged {
      handled = handled + 1
    }
  }
  handled
}
