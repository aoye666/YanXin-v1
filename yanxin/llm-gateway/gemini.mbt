///|
/// Google Gemini 适配器：POST {base}/models/<model>:generateContent。
/// 与 OpenAI 的差异：
/// - 鉴权：x-goog-api-key 头（不是 Bearer）
/// - base_url 缺版本段时自动补 /v1beta
/// - 请求：messages → contents（assistant → role:model）；system → systemInstruction；
///   采样参数放 generationConfig；tools → functionDeclarations
/// - 响应：candidates[0].content.parts（text / functionCall）；finishReason；
///   usageMetadata.promptTokenCount / candidatesTokenCount
/// - 流式：:streamGenerateContent?alt=sse，每个 data 是一块 GenerateContentResponse
/// - 模型发现：GET {base}/models → {models:[{name:"models/xxx", supportedGenerationMethods}]}

///|
/// Gemini 请求头（chat 与 /models 发现共用）。
pub fn gemini_headers(
  api_key : String,
) -> Map[@http.CaseInsensitiveString, String] {
  let headers : Map[@http.CaseInsensitiveString, String] = Map([])
  headers[@http.CaseInsensitiveString("content-type")] = "application/json"
  if api_key != "" {
    headers[@http.CaseInsensitiveString("x-goog-api-key")] = api_key
  }
  headers
}

///|
/// 规范化 Gemini base：已带 /v1beta 或 /v1 版本段就用原样，否则补 /v1beta。
pub fn gemini_base(base_url : String) -> String {
  let trimmed = trim_base(base_url)
  if trimmed.has_suffix("/v1beta") || trimmed.has_suffix("/v1") {
    trimmed
  } else {
    trimmed + "/v1beta"
  }
}

///|
/// Gemini chat URL：模型名在路径里，流式换 :streamGenerateContent?alt=sse。
pub fn gemini_chat_url(
  base_url : String,
  model : String,
  stream~ : Bool = false,
) -> String {
  let suffix = if stream {
    ":streamGenerateContent?alt=sse"
  } else {
    ":generateContent"
  }
  gemini_base(base_url) + "/models/" + model + suffix
}

///|
/// 构造 Gemini 请求体（模型名在 URL 里，不在 body）。
pub fn build_gemini_body(request : ChatRequest) -> Json {
  // tool_call_id → 函数名：Gemini 的 functionResponse 需要 name 而不是 id。
  let call_names : Map[String, String] = Map([])
  for message in request.messages {
    for (id, name, _args) in msg_tool_calls(message) {
      if id != "" {
        call_names[id] = name
      }
    }
  }
  let system = StringBuilder()
  let contents : Array[Json] = []
  for message in request.messages {
    let role = msg_role(message)
    let text = msg_text(message)
    if role == "system" {
      if system.to_string() != "" {
        system.write_string("\n")
      }
      system.write_string(text)
    } else if role == "tool" {
      let id = msg_tool_call_id(message)
      let name = match call_names.get(id) {
        Some(value) => value
        None => id
      }
      contents.push(
        Json::object({
          "role": Json::string("user"),
          "parts": Json::array([
            Json::object({
              "functionResponse": Json::object({
                "name": Json::string(name),
                "response": Json::object({ "result": Json::string(text) }),
              }),
            }),
          ]),
        }),
      )
    } else {
      let parts : Array[Json] = []
      if text != "" {
        parts.push(Json::object({ "text": Json::string(text) }))
      }
      for (_id, name, args) in msg_tool_calls(message) {
        let args_json = @json.parse(args) catch { _ => Json::object(Map([])) }
        parts.push(
          Json::object({
            "functionCall": Json::object({
              "name": Json::string(name),
              "args": args_json,
            }),
          }),
        )
      }
      if parts.length() > 0 {
        contents.push(
          Json::object({
            "role": Json::string(
              if role == "assistant" {
                "model"
              } else {
                "user"
              },
            ),
            "parts": Json::array(parts),
          }),
        )
      }
    }
  }
  let fields : Map[String, Json] = Map([("contents", Json::array(contents))])
  let system_text = system.to_string()
  if system_text != "" {
    fields["systemInstruction"] = Json::object({
      "parts": Json::array([Json::object({ "text": Json::string(system_text) })]),
    })
  }
  let generation : Map[String, Json] = Map([])
  match request.temperature {
    Some(value) => generation["temperature"] = Json::number(value)
    None => ()
  }
  match request.max_tokens {
    Some(value) =>
      generation["maxOutputTokens"] = Json::number(value.to_double())
    None => ()
  }
  if generation.length() > 0 {
    fields["generationConfig"] = Json::object(generation)
  }
  if request.tools.length() > 0 {
    let declarations : Array[Json] = []
    for tool in request.tools {
      let func = json_map(map_value(json_map(tool), "function"))
      if map_text(func, "name") != "" {
        let entry : Map[String, Json] = Map([
          ("name", Json::string(map_text(func, "name"))),
        ])
        match func.get("description") {
          Some(value) => entry["description"] = value
          None => ()
        }
        match func.get("parameters") {
          Some(value) => entry["parameters"] = value
          None => ()
        }
        declarations.push(Json::object(entry))
      }
    }
    if declarations.length() > 0 {
      fields["tools"] = Json::array([
        Json::object({ "functionDeclarations": Json::array(declarations) }),
      ])
    }
  }
  Json::object(fields)
}

///|
/// 解析 Gemini 非流式响应为 `ChatResult`。
pub fn parse_gemini_reply(
  body : Json,
  prompt_text : String,
) -> ChatResult raise LlmError {
  let map = match body {
    Object(map) => map
    _ =>
      raise LlmError::Upstream(
        message="上游响应不是对象",
        status=0,
        retryable=false,
      )
  }
  if map.get("error") is Some(error) {
    raise LlmError::Upstream(
      message="上游返回错误：\{error.stringify()}",
      status=0,
      retryable=false,
    )
  }
  let candidates = match map.get("candidates") {
    Some(Array(items)) if items.length() > 0 => items
    _ =>
      raise LlmError::Upstream(
        message="上游响应缺少 candidates",
        status=0,
        retryable=false,
      )
  }
  let first = json_map(candidates[0])
  let parts = map_array(json_map(map_value(first, "content")), "parts")
  let content = StringBuilder()
  let tool_calls : Array[Json] = []
  for part in parts {
    let fields = json_map(part)
    match fields.get("text") {
      Some(String(text)) => content.write_string(text)
      _ => ()
    }
    match fields.get("functionCall") {
      Some(Object(call)) => {
        let args = match call.get("args") {
          Some(value) => value.stringify()
          None => "{}"
        }
        // Gemini 没有 call id，生成一个确定性的占位 id。
        tool_calls.push(
          openai_tool_call(
            "call_" + tool_calls.length().to_string(),
            map_text(call, "name"),
            args,
          ),
        )
      }
      _ => ()
    }
  }
  let text = content.to_string()
  let finish = if tool_calls.length() > 0 {
    "tool_calls"
  } else {
    match map_text(first, "finishReason") {
      "MAX_TOKENS" => "length"
      "STOP" | "" => "stop"
      other => other.to_lower()
    }
  }
  let usage = json_map(map_value(map, "usageMetadata"))
  let (input_tokens, output_tokens, estimated) = if usage.length() > 0 {
    usage_tokens(
      usage,
      prompt_text,
      text,
      input_key="promptTokenCount",
      output_key="candidatesTokenCount",
    )
  } else {
    (estimate_tokens(prompt_text), estimate_tokens(text), true)
  }
  {
    content: text,
    tool_calls,
    finish_reason: finish,
    input_tokens,
    output_tokens,
    estimated_tokens: estimated,
  }
}

///|
/// 解析 Gemini /models 响应：name 去掉 "models/" 前缀；
/// 带 supportedGenerationMethods 时只保留支持 generateContent 的模型。
pub fn parse_gemini_model_ids(body : Json) -> Array[String] {
  let items = map_array(json_map(body), "models")
  let out : Array[String] = []
  for item in items {
    let fields = json_map(item)
    let name = map_text(fields, "name")
    if name == "" {
      continue
    }
    match fields.get("supportedGenerationMethods") {
      Some(Array(methods)) => {
        let mut supports = false
        for entry in methods {
          match entry {
            String(text) => if text == "generateContent" { supports = true }
            _ => ()
          }
        }
        if !supports {
          continue
        }
      }
      _ => ()
    }
    let id = if name.has_prefix("models/") { name[7:].to_owned() } else { name }
    out.push(id)
  }
  out
}

///|
/// Gemini 流式分片（每块是一个 GenerateContentResponse）→ OpenAI 形状分片。
pub fn gemini_stream_chunk(chunk : Json) -> Json? {
  let candidates = map_array(json_map(chunk), "candidates")
  if candidates.length() == 0 {
    return None
  }
  let first = json_map(candidates[0])
  let parts = map_array(json_map(map_value(first, "content")), "parts")
  let text = StringBuilder()
  let thought = StringBuilder()
  for part in parts {
    let fields = json_map(part)
    match fields.get("text") {
      Some(String(value)) =>
        if fields.get("thought") is Some(True) {
          thought.write_string(value)
        } else {
          text.write_string(value)
        }
      _ => ()
    }
  }
  if thought.to_string() != "" {
    Some(openai_reasoning_chunk(thought.to_string()))
  } else if text.to_string() != "" {
    Some(openai_content_chunk(text.to_string()))
  } else {
    match map_text(first, "finishReason") {
      "" => None
      "MAX_TOKENS" => Some(openai_finish_chunk("length"))
      _ => Some(openai_finish_chunk("stop"))
    }
  }
}
