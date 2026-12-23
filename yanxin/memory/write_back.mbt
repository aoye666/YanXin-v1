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
  session_id~ : String = "",
  seq~ : Int32 = 0,
  dedupe_threshold~ : Double = 0.9,
  retries~ : Int32 = 0,
) -> WriteBackResult {
  let facts = extract_turn_facts(user_text, assistant_text)
  // `source_ref` 没显式给时，用会话 + 消息序号拼出真实来源（可溯源到哪句话）。
  let effective_ref = if source_ref != "" {
    source_ref
  } else if session_id != "" {
    if seq > 0 {
      "session:" + session_id + "#seq:" + seq.to_string()
    } else {
      "session:" + session_id
    }
  } else {
    ""
  }
  let mut written = 0
  let mut merged = 0
  let mut failed = 0
  let errors : Array[String] = []
  for fact in facts {
    let mut created = false
    let mut was_merged = false
    let mut error : String? = None
    let mut attempt = 0
    while attempt <= retries {
      let (c, m, e) = persist_fact(
        db, bucket, fact, source, visibility, effective_ref, dedupe_threshold,
      )
      created = c
      was_merged = m
      error = e
      match e {
        Some(_) => attempt = attempt + 1
        None => break
      }
    }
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
  source_ref~ : String = "",
) -> Int32 {
  let facts = extract_facts(text)
  let mut handled = 0
  for fact in facts {
    let (created, merged, _) = persist_fact(
      db, bucket, fact, source, visibility, source_ref, dedupe_threshold,
    )
    if created || merged {
      handled = handled + 1
    }
  }
  handled
}

///|
/// 带日志的写回：跑完 `write_back_turn` 后，把失败写进 `foundation/log`
/// （`event = memory_write_back_failed`）。
///
/// 日志只记元数据（桶、来源、失败条数、重试次数、错误文本），**不记**用户
/// 消息正文。写回失败仍然不抛出：失败条数由返回值给出，调用方可以下一轮
/// 用同样的输入重试（`write_back_turn` 走去重，重试是幂等的）。
pub async fn write_back_turn_logged(
  db : @storage.Db,
  log : @log.Logger,
  bucket : Bucket,
  source : String,
  visibility : Visibility,
  user_text : String,
  assistant_text~ : String = "",
  source_ref~ : String = "",
  session_id~ : String = "",
  seq~ : Int32 = 0,
  dedupe_threshold~ : Double = 0.9,
  retries~ : Int32 = 0,
) -> WriteBackResult {
  let result = write_back_turn(
    db,
    bucket,
    source,
    visibility,
    user_text,
    assistant_text~,
    source_ref~,
    session_id~,
    seq~,
    dedupe_threshold~,
    retries~,
  )
  if result.failed() > 0 {
    let first_error = if result.errors().length() > 0 {
      result.errors()[0]
    } else {
      ""
    }
    log.log(
      @log.Warn,
      "memory",
      "记忆写回失败",
      category="memory",
      event="memory_write_back_failed",
      metadata=@log.redact_json({
        "bucket_id": Json::string(bucket.id()),
        "source": Json::string(source),
        "failed": Json::number(result.failed().to_double()),
        "retries": Json::number(retries.to_double()),
        "error": Json::string(first_error),
      }),
    ) catch {
      _ => ()
    }
  }
  result
}
