///|
/// 上下文组装输入（纯数据，便于单测）。
pub struct ContextInput {
  /// 人格三件套（已转成 system 消息）。
  persona : Array[Message]
  /// 当前模式提示（作为一条 system 消息追加）。
  mode_prompt : String
  /// 相关记忆（作为 system 消息追加）。
  memory : Array[Message]
  /// 历史消息（按时间升序）。
  history : Array[Message]
  /// token 预算。
  budget_tokens : Int32
}

///|
pub fn ContextInput::new(
  persona~ : Array[Message],
  mode_prompt~ : String = "",
  memory~ : Array[Message] = [],
  history~ : Array[Message] = [],
  budget_tokens~ : Int32 = 8192,
) -> ContextInput {
  { persona, mode_prompt, memory, history, budget_tokens, }
}

///|
/// 上下文组装输出。
pub struct ContextOutput {
  /// 最终发给模型的消息数组。
  pub messages : Array[Message]
  /// 被滑动窗口丢弃的历史条数。
  pub dropped : Int32
  /// 估算 token 总数。
  pub tokens : Int32
}

///|
/// 上下文组装（纯函数）：固定注入 + 滑动窗口 + 预算。
///
/// 顺序：
/// 1. 人格三件套（system）
/// 2. 模式提示（system）
/// 3. 注入器追加的 system 消息（`injector~`，默认无）
/// 4. 相关记忆（system，先过 `reranker~` 重排）
/// 5. 历史消息（从最新往回填，直到预算用完）
///
/// 历史按「保最近」裁剪：预算不足时丢弃最旧的。
/// 固定注入（1–4）不受预算裁剪——人格与模式是 Agent 之所以是它自己的前提。
pub fn assemble(
  input : ContextInput,
  injector~ : &ContextInjector? = None,
  reranker~ : &Reranker? = None,
) -> ContextOutput {
  let messages : Array[Message] = []
  let mut used : Int32 = 0
  for message in input.persona {
    messages.push(message)
    used = used + estimate_message_tokens(message)
  }
  if input.mode_prompt != "" {
    let prompt = Message::new(System, input.mode_prompt)
    messages.push(prompt)
    used = used + estimate_message_tokens(prompt)
  }
  let injected = match injector {
    Some(value) => (value).inject(input)
    None => {
      let empty : Array[Message] = []
      empty
    }
  }
  for message in injected {
    messages.push(message)
    used = used + estimate_message_tokens(message)
  }
  let memory = match reranker {
    Some(value) => (value).rerank(input.memory)
    None => input.memory
  }
  for message in memory {
    messages.push(message)
    used = used + estimate_message_tokens(message)
  }
  // 历史从最新往回填，再整体反转回时间序。
  let kept : Array[Message] = []
  let mut dropped : Int32 = 0
  let mut index = input.history.length() - 1
  while index >= 0 {
    let message = input.history[index]
    let cost = estimate_message_tokens(message)
    if used + cost > input.budget_tokens {
      dropped = dropped + (index + 1)
      break
    }
    kept.push(message)
    used = used + cost
    index = index - 1
  }
  kept.rev_in_place()
  for message in kept {
    messages.push(message)
  }
  { messages, dropped, tokens: used, }
}

///|
/// 估算一条消息的 token 数：正文 + 工具调用/结果的 JSON 体积。
///
/// 复用 `llm-gateway` 的近似估算（按字符数 / 4，中文按 1 字 1 token 上浮）。
pub fn estimate_message_tokens(message : Message) -> Int32 {
  let mut total = @llm-gateway.estimate_tokens(message.content)
  for call in message.tool_calls {
    total = total + @llm-gateway.estimate_tokens(call.stringify())
  }
  for result in message.tool_results {
    total = total + @llm-gateway.estimate_tokens(result.stringify())
  }
  total
}

///|
/// 工具结果截断：超过 `max_tokens` 时保留头部并标注 `[truncated]`。
///
/// 返回 `(截断后的结果, 是否被截断)`。截断后是一个带
/// `truncated` / `original_chars` / `original_tokens` / `preview` 的对象，
/// `preview` 末尾带 `…[truncated]`，模型能看出这不是完整结果。
pub fn truncate_tool_result(result : Json, max_tokens~ : Int32) -> (Json, Bool) {
  let text = result.stringify()
  let tokens = @llm-gateway.estimate_tokens(text)
  if tokens <= max_tokens {
    return (result, false)
  }
  // 按 token 上限反推字符数（保守按 1 token ≈ 2 字符截断）。
  let limit : Int32 = if max_tokens > 0 { max_tokens * 2 } else { 0 }
  let preview = StringBuilder()
  let mut count : Int32 = 0
  for ch in text {
    if count >= limit {
      break
    }
    preview.write_char(ch)
    count = count + 1
  }
  preview.write_string("\n…[truncated]")
  (
    Json::object({
      "truncated": Json::boolean(true),
      "original_chars": Json::number(text.length().to_double()),
      "original_tokens": Json::number(tokens.to_double()),
      "preview": Json::string(preview.to_string()),
    }),
    true,
  )
}

///|
/// 大内容引用：图片等大内容不进上下文正文，只留附件引用。
pub fn attachment_ref(kind : String, path : String, bytes : Int64) -> Json {
  Json::object({
    "type": Json::string("attachment"),
    "kind": Json::string(kind),
    "path": Json::string(path),
    "bytes": Json::number(bytes.to_double()),
  })
}
