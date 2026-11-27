///|
/// 消息角色（对应 OpenAI chat 的 role）。
pub(all) enum Role {
  System
  User
  Assistant
  Tool
}

///|
pub fn Role::to_string(self : Role) -> String {
  match self {
    System => "system"
    User => "user"
    Assistant => "assistant"
    Tool => "tool"
  }
}

///|
/// 消息模型错误。
pub(all) suberror MessageError {
  MessageError(message~ : String)
}

///|
fn message_error(message : String) -> MessageError {
  MessageError::MessageError(message~)
}

///|
pub fn Role::from_string(value : String) -> Role raise MessageError {
  match value {
    "system" => System
    "user" => User
    "assistant" => Assistant
    "tool" => Tool
    _ => raise message_error("未知消息角色：\{value}")
  }
}

///|
/// 一条消息（对应 `messages` 表一行）。
///
/// `tool_calls` / `tool_results` 用 `Json` 数组承载，保持对 OpenAI 形状的直通，
/// 避免为每种工具结果写一套强类型。
pub struct Message {
  role : Role
  content : String
  tool_calls : Array[Json]
  tool_results : Array[Json]
  tokens : Int32
}

///|
pub fn Message::new(role : Role, content : String) -> Message {
  { role, content, tool_calls: [], tool_results: [], tokens: 0, }
}

///|
pub fn Message::with_tool_calls(self : Message, calls : Array[Json]) -> Message {
  { ..self, tool_calls: calls, }
}

///|
pub fn Message::with_tool_results(
  self : Message,
  results : Array[Json],
) -> Message {
  { ..self, tool_results: results, }
}

///|
pub fn Message::with_tokens(self : Message, tokens : Int32) -> Message {
  { ..self, tokens, }
}

///|
pub fn Message::to_json(self : Message) -> Json {
  Json::object({
    "role": Json::string(self.role.to_string()),
    "content": Json::string(self.content),
    "tool_calls": Json::array(self.tool_calls),
    "tool_results": Json::array(self.tool_results),
    "tokens": Json::number(self.tokens.to_double()),
  })
}

///|
pub fn Message::from_json(value : Json) -> Message raise MessageError {
  let map = match value {
    Object(map) => map
    _ => raise message_error("消息必须是 JSON 对象")
  }
  let role = match map.get("role") {
    Some(String(text)) => Role::from_string(text)
    _ => raise message_error("消息缺少字符串字段 role")
  }
  let content = match map.get("content") {
    Some(String(text)) => text
    _ => raise message_error("消息缺少字符串字段 content")
  }
  let tool_calls = match map.get("tool_calls") {
    Some(Array(items)) => items
    _ => []
  }
  let tool_results = match map.get("tool_results") {
    Some(Array(items)) => items
    _ => []
  }
  let tokens = match map.get("tokens") {
    Some(Number(value, ..)) => value.to_int()
    _ => 0
  }
  { role, content, tool_calls, tool_results, tokens, }
}

///|
/// 序列化成 SQLite 文本列（`tool_calls_json` / `tool_results_json`）。
pub fn encode_json_array(items : Array[Json]) -> String {
  Json::array(items).stringify()
}

///|
/// 从 SQLite 文本列反序列化；空串或非法 JSON 视为空数组。
pub fn decode_json_array(text : String) -> Array[Json] {
  if text == "" {
    return []
  }
  let value = @json.parse(text) catch { _ => return [] }
  match value {
    Array(items) => items
    _ => []
  }
}
