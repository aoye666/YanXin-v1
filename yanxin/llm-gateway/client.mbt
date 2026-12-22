///|
/// SSE 解析：从一行里取出 `data:` 之后的负载；非 data 行返回 None。
pub fn parse_sse_line(line : String) -> String? {
  let trimmed = line.trim()
  if trimmed == "" {
    return None
  }
  if trimmed.has_prefix(":") {
    return None
  }
  if !trimmed.has_prefix("data:") {
    return None
  }
  let payload : String = "\{trimmed[5:].to_owned().trim()}"
  Some(payload)
}

///|
/// 把一串 SSE 文本解析为 data 负载列表（不含 `[DONE]`）。
pub fn parse_sse_body(body : String) -> Array[String] {
  let out : Array[String] = []
  for raw_line in body.split("\n") {
    let line : String = raw_line.to_owned()
    match parse_sse_line(line) {
      Some(payload) => if payload != "[DONE]" { out.push(payload) }
      None => ()
    }
  }
  out
}

///|
/// 一个流式增量：内容增量 + 思维链增量 + 工具调用增量 + 结束原因。
pub struct StreamDelta {
  content : String
  reasoning : String
  tool_call_json : String
  finish_reason : String
}

///|
/// 从 OpenAI 兼容的流式分片里取增量。
/// 思维链字段兼容 `reasoning_content`（DeepSeek）/ `reasoning` / `reasoning_text`。
pub fn delta_of(chunk : Json) -> StreamDelta {
  let map = match chunk {
    Object(map) => map
    _ => Map([])
  }
  let choice = match map.get("choices") {
    Some(Array(items)) =>
      if items.length() > 0 {
        match items[0] {
          Object(choice) => choice
          _ => Map([])
        }
      } else {
        Map([])
      }
    _ => Map([])
  }
  let delta = match choice.get("delta") {
    Some(Object(delta)) => delta
    _ => Map([])
  }
  let content = match delta.get("content") {
    Some(String(text)) => text
    _ => ""
  }
  let reasoning = match delta.get("reasoning_content") {
    Some(String(text)) => text
    _ =>
      match delta.get("reasoning") {
        Some(String(text)) => text
        _ =>
          match delta.get("reasoning_text") {
            Some(String(text)) => text
            _ => ""
          }
      }
  }
  let tool_call_json = match delta.get("tool_calls") {
    Some(value) => value.stringify()
    None => ""
  }
  let finish_reason = match choice.get("finish_reason") {
    Some(String(reason)) => reason
    _ => ""
  }
  { content, reasoning, tool_call_json, finish_reason, }
}

///|
/// 把流式增量聚合成完整结果。
pub fn aggregate_deltas(
  deltas : Array[StreamDelta],
) -> (String, String, String) {
  let content = StringBuilder()
  let tools = StringBuilder()
  let mut finish = ""
  for delta in deltas {
    content.write_string(delta.content)
    if delta.tool_call_json != "" {
      if tools.to_string() != "" {
        tools.write_string(",")
      }
      tools.write_string(delta.tool_call_json)
    }
    if delta.finish_reason != "" {
      finish = delta.finish_reason
    }
  }
  (content.to_string(), tools.to_string(), finish)
}
