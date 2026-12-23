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
/// 摘要调用的系统提示：只做压缩，不带人格 / 记忆 / 工具。
fn summary_prompt() -> String {
  "你是对话压缩器。把给你的历史对话转录压缩成一段简洁摘要，必须保留：" +
  "用户身份与偏好、已确认的事实与结论、未完成的待办、重要工具调用的关键结果。" +
  "不要编造，不要寒暄，只输出摘要正文，控制在 400 字以内。"
}

///|
/// 把文本裁到 `limit` 个字符（超长时末尾标注 `…`）。
fn clip_chars(text : String, limit : Int32) -> String {
  if limit <= 0 || text.length() <= limit {
    return text
  }
  let out = StringBuilder()
  let mut count = 0
  for ch in text {
    if count >= limit {
      break
    }
    out.write_char(ch)
    count = count + 1
  }
  out.write_string("…")
  out.to_string()
}

///|
/// 把一组消息转录成 `[role] 正文` 的文本，供摘要模型阅读。
///
/// 每条消息正文与工具调用 / 结果都单独裁剪（避免单条大工具结果吃光配额），
/// 整体再按 `max_chars` 截开——摘要调用本身不能撑爆上下文。
pub fn summarize_transcript(
  messages : Array[Message],
  max_chars~ : Int32 = 12000,
) -> String {
  let out = StringBuilder()
  for message in messages {
    out.write_string("[" + message.role.to_string() + "] ")
    out.write_string(clip_chars(message.content, 2000))
    if message.tool_calls.length() > 0 {
      out.write_string(" <tool_calls>")
      out.write_string(
        clip_chars(Json::array(message.tool_calls).stringify(), 500),
      )
      out.write_string("</tool_calls>")
    }
    if message.tool_results.length() > 0 {
      out.write_string(" <tool_results>")
      out.write_string(
        clip_chars(Json::array(message.tool_results).stringify(), 500),
      )
      out.write_string("</tool_results>")
    }
    out.write_string("\n")
  }
  let text = out.to_string()
  if max_chars > 0 {
    clip_chars(text, max_chars)
  } else {
    text
  }
}

///|
/// 用 LLM 把一段历史消息摘要成一段文本（**同步调用**，返回摘要正文）。
///
/// 走 `llm-gateway` 的常规路由（与对话同一个 provider / model），也可以像
/// `LoopConfig::with_provider` 那样显式指定上游 + 模型。失败抛
/// `CompressError`，由调用方决定是否退化成「这轮不压缩，继续对话」。
pub async fn Compression::summarize(
  gateway : @llm-gateway.GatewayConfig,
  key_lookup : (String) -> String,
  messages : Array[Message],
  model_alias~ : String = "default",
  provider_name~ : String = "",
  model_name~ : String = "",
  max_chars~ : Int32 = 12000,
) -> String raise CompressError {
  guard messages.length() > 0 else {
    raise compress_error("没有可摘要的消息")
  }
  let transcript = summarize_transcript(messages, max_chars~)
  let request = @llm-gateway.ChatRequest::new(model_alias).with_messages([
    Json::object({
      "role": Json::string("system"),
      "content": Json::string(summary_prompt()),
    }),
    Json::object({
      "role": Json::string("user"),
      "content": Json::string("以下是需要压缩的历史对话：\n\n" + transcript),
    }),
  ])
  let result = if provider_name != "" {
    let provider = @llm-gateway.find_provider(gateway, provider_name) catch {
      _ => raise compress_error("摘要调用失败：找不到上游 \{provider_name}")
    }
    @llm-gateway.chat_once(
      provider.base_url,
      key_lookup(provider.key_ref),
      request,
      model_name,
      timeout_ms=gateway.governance.timeout_ms,
      protocol=provider.protocol,
    ) catch {
      error =>
        raise compress_error(
          "摘要调用失败：" + @llm-gateway.LlmError::error_code(error),
        )
    }
  } else {
    @llm-gateway.chat_with_route(gateway, key_lookup, model_alias, request) catch {
      error =>
        raise compress_error(
          "摘要调用失败：" + @llm-gateway.LlmError::error_code(error),
        )
    }
  }
  let summary = result.content.trim().to_owned()
  guard summary != "" else {
    raise compress_error("摘要为空")
  }
  summary
}

///|
/// 手动压缩入口：把 `[from_seq, to_seq]` 的消息交给 LLM 摘要，再落一条
/// `compressions` 记录（`token_before` / `token_after` 都是估算值）。
///
/// 自动触发在 `loop.mbt` 的 `maybe_compact`，这是运维 / 控制台手动触发用的
/// 同一个实现。
pub async fn Compression::compress(
  db : @storage.Db,
  gateway : @llm-gateway.GatewayConfig,
  key_lookup : (String) -> String,
  session_id : String,
  from_seq : Int32,
  to_seq : Int32,
  messages : Array[Message],
  model_alias~ : String = "default",
  provider_name~ : String = "",
  model_name~ : String = "",
) -> Compression raise CompressError {
  guard from_seq <= to_seq else {
    raise compress_error("压缩区间非法：from_seq > to_seq")
  }
  let mut tokens_before = 0
  for message in messages {
    tokens_before = tokens_before + estimate_message_tokens(message)
  }
  let summary = Compression::summarize(
    gateway,
    key_lookup,
    messages,
    model_alias~,
    provider_name~,
    model_name~,
  ) catch {
    error => raise error
  }
  let tokens_after = @llm-gateway.estimate_tokens(summary)
  Compression::record(
    db,
    session_id,
    from_seq,
    to_seq,
    summary,
    tokens_before,
    tokens_after,
  )
}

///|
/// 当前生效（未回滚）的压缩区间（按 id 升序）。
pub fn Compression::active_ranges(
  db : @storage.Db,
  session_id : String,
) -> Array[Compression] raise CompressError {
  let records = Compression::list(db, session_id) catch { error => raise error }
  let active : Array[Compression] = []
  for record in records {
    if !record.reverted() {
      active.push(record)
    }
  }
  active
}

///|
/// 未被任何生效压缩记录覆盖的历史消息（保留 `seq`）。
pub fn Compression::visible_pairs(
  db : @storage.Db,
  session_id : String,
  history : Array[(Int32, Message)],
) -> Array[(Int32, Message)] raise CompressError {
  let active = Compression::active_ranges(db, session_id) catch {
    error => raise error
  }
  let visible : Array[(Int32, Message)] = []
  for pair in history {
    let (seq, _message) = pair
    let mut covered = false
    for record in active {
      if seq >= record.from_seq() && seq <= record.to_seq() {
        covered = true
      }
    }
    if !covered {
      visible.push(pair)
    }
  }
  visible
}

///|
/// 组装上下文用的历史：生效压缩记录的摘要（system 消息，前置）+ 未被压缩
/// 覆盖的原始消息。
///
/// 摘要只在 `compressions` 表里保存（原消息不删，保留来源）；回滚一次压缩
/// 就是让它的摘要不再进上下文、原消息重新可见——这正是 `revert` 之后
/// 「上下文恢复」的实现方式。
pub fn Compression::context_history(
  db : @storage.Db,
  session_id : String,
  history : Array[(Int32, Message)],
) -> Array[Message] raise CompressError {
  let active = Compression::active_ranges(db, session_id) catch {
    error => raise error
  }
  let messages : Array[Message] = []
  for record in active {
    messages.push(
      Message::new(
        System,
        "以下是更早对话的摘要（seq " +
        record.from_seq().to_string() +
        "–" +
        record.to_seq().to_string() +
        "）：\n" +
        record.summary(),
      ),
    )
  }
  let visible = Compression::visible_pairs(db, session_id, history) catch {
    error => raise error
  }
  for pair in visible {
    messages.push(pair.1)
  }
  messages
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
