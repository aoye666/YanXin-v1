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
/// 写回：从一条用户消息里抽取事实并落库（带去重）。
///
/// 返回实际写入的记忆条数（被去重合并的不算新增）。
/// 写回失败**不抛错**（记日志即可），避免阻塞对话。
pub fn write_back_message(
  db : @storage.Db,
  bucket : Bucket,
  source : String,
  visibility : Visibility,
  text : String,
  dedupe_threshold~ : Double = 0.9,
) -> Int32 {
  let facts = extract_facts(text)
  let mut written = 0
  for fact in facts {
    let outcome = try {
      let _ = write_with_dedupe(
        db,
        bucket,
        fact.kind,
        fact.content,
        source,
        visibility,
        importance=fact.importance,
        source_ref="",
        dedupe_threshold~,
      ) catch {
        e => raise e
      }
      true
    } catch {
      _ => false
    }
    if outcome {
      written = written + 1
    }
  }
  written
}
