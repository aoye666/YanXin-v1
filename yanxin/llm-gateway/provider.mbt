///|
/// 一次对话请求。`model` 是别名或上游模型名；`messages` 用 OpenAI 兼容形状。
pub(all) struct ChatRequest {
  model : String
  messages : Array[Json]
  tools : Array[Json]
  temperature : Double?
  max_tokens : Int32?
  stream : Bool
}

///|
/// 一次对话结果。
pub(all) struct ChatResult {
  content : String
  tool_calls : Array[Json]
  finish_reason : String
  input_tokens : Int32
  output_tokens : Int32
  estimated_tokens : Bool
}

///|
/// 统一错误分类。
pub(all) suberror LlmError {
  Auth(message~ : String)
  RateLimit(message~ : String, retry_after_ms~ : Int32)
  Upstream(message~ : String, status~ : Int32, retryable~ : Bool)
  NoAdapter(model~ : String)
  Timeout(message~ : String)
  BadRequest(message~ : String)
}

///|
pub fn LlmError::message(self : LlmError) -> String {
  match self {
    Auth(message~) => message
    RateLimit(message~, ..) => message
    Upstream(message~, ..) => message
    NoAdapter(model~) => "没有可用的 provider：\{model}"
    Timeout(message~) => message
    BadRequest(message~) => message
  }
}

///|
pub fn LlmError::retryable(self : LlmError) -> Bool {
  match self {
    RateLimit(..) => true
    Upstream(retryable~, ..) => retryable
    Timeout(..) => true
    _ => false
  }
}

///|
pub fn LlmError::error_code(self : LlmError) -> String {
  match self {
    Auth(..) => "AUTH"
    RateLimit(..) => "RATE_LIMIT"
    Upstream(..) => "UPSTREAM"
    NoAdapter(..) => "NO_ADAPTER"
    Timeout(..) => "TIMEOUT"
    BadRequest(..) => "BAD_REQUEST"
  }
}

///|
/// 粗略 token 估算：中文按 1 字 ≈ 1 token，英文按 4 字符 ≈ 1 token。
/// 上游没有返回 usage 时使用，并标记 estimated。
pub fn estimate_tokens(text : String) -> Int32 {
  let mut cjk = 0
  let mut other = 0
  for ch in text {
    let code = ch.to_int()
    if code >= 0x4E00 && code <= 0x9FFF {
      cjk = cjk + 1
    } else {
      other = other + 1
    }
  }
  cjk + (other + 3) / 4
}

///|
/// 从 usage 对象里读输入/输出 token；字段缺失的一侧用估算。
/// 各协议字段名不同（prompt_tokens / input_tokens / promptTokenCount），
/// 由调用方指定键名。
pub fn usage_tokens(
  usage : Map[String, Json],
  prompt_text : String,
  completion_text : String,
  input_key~ : String,
  output_key~ : String,
) -> (Int32, Int32, Bool) {
  let input = match usage.get(input_key) {
    Some(Number(value, ..)) => value.to_int()
    _ => estimate_tokens(prompt_text)
  }
  let output = match usage.get(output_key) {
    Some(Number(value, ..)) => value.to_int()
    _ => estimate_tokens(completion_text)
  }
  (input, output, false)
}

///|
/// 从上游响应里读 usage（可指定字段名）；缺失时用估算。
pub fn read_usage_named(
  body : Json,
  prompt_text : String,
  completion_text : String,
  input_key~ : String,
  output_key~ : String,
) -> (Int32, Int32, Bool) {
  let map = match body {
    Object(map) => map
    _ => Map([])
  }
  match map.get("usage") {
    Some(Object(usage)) =>
      usage_tokens(usage, prompt_text, completion_text, input_key~, output_key~)
    _ => (estimate_tokens(prompt_text), estimate_tokens(completion_text), true)
  }
}

///|
/// 从上游响应里读 usage；缺失时用估算（OpenAI 兼容字段名）。
pub fn read_usage(
  body : Json,
  prompt_text : String,
  completion_text : String,
) -> (Int32, Int32, Bool) {
  read_usage_named(
    body,
    prompt_text,
    completion_text,
    input_key="prompt_tokens",
    output_key="completion_tokens",
  )
}

///|
/// 把 HTTP 状态码映射为 `LlmError`。
pub fn error_from_status(
  status : Int32,
  body : String,
  retry_after_ms~ : Int32 = 0,
) -> LlmError {
  if status == 401 || status == 403 {
    LlmError::Auth(message="上游鉴权失败（\{status}）：\{body}")
  } else if status == 429 {
    LlmError::RateLimit(message="上游限流：\{body}", retry_after_ms~)
  } else if status == 408 {
    LlmError::Timeout(message="上游超时：\{body}")
  } else if status >= 400 && status < 500 {
    LlmError::BadRequest(message="上游拒绝请求（\{status}）：\{body}")
  } else {
    LlmError::Upstream(
      message="上游错误（\{status}）：\{body}",
      status~,
      retryable=true,
    )
  }
}

///|
/// 构造一个最小对话请求。
pub fn ChatRequest::new(model : String) -> ChatRequest {
  {
    model,
    messages: [],
    tools: [],
    temperature: None,
    max_tokens: None,
    stream: false,
  }
}

///|
pub fn ChatRequest::with_messages(
  self : ChatRequest,
  messages : Array[Json],
) -> ChatRequest {
  { ..self, messages, }
}

///|
pub fn ChatRequest::with_tools(
  self : ChatRequest,
  tools : Array[Json],
) -> ChatRequest {
  { ..self, tools, }
}

///|
pub fn ChatRequest::with_temperature(
  self : ChatRequest,
  temperature : Double,
) -> ChatRequest {
  { ..self, temperature: Some(temperature), }
}

///|
pub fn ChatRequest::with_stream(
  self : ChatRequest,
  stream : Bool,
) -> ChatRequest {
  { ..self, stream, }
}

///|
/// 构造一个最小对话结果（测试与聚合用）。
pub fn ChatResult::new(content : String) -> ChatResult {
  {
    content,
    tool_calls: [],
    finish_reason: "stop",
    input_tokens: 0,
    output_tokens: 0,
    estimated_tokens: false,
  }
}
