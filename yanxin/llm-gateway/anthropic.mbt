///|
/// Anthropic Messages 适配器：POST {base}/messages。
/// 与 OpenAI 的差异：
/// - 鉴权：x-api-key + anthropic-version: 2023-06-01（不是 Bearer）
/// - 请求：system 消息抽出来放顶层 system；max_tokens 必填；
///   tool 结果 → user 消息的 tool_result 块；assistant.tool_calls → tool_use 块
/// - 响应：content 块数组（text / tool_use）；stop_reason；usage.input_tokens/output_tokens
/// - 流式：content_block_delta / message_delta 等事件

///|
/// Anthropic 请求头（chat 与 /models 发现共用）。
pub fn anthropic_headers(
  api_key : String,
) -> Map[@http.CaseInsensitiveString, String] {
  let headers : Map[@http.CaseInsensitiveString, String] = Map([])
  headers[@http.CaseInsensitiveString("content-type")] = "application/json"
  if api_key != "" {
    headers[@http.CaseInsensitiveString("x-api-key")] = api_key
  }
  headers[@http.CaseInsensitiveString("anthropic-version")] = "2023-06-01"
  headers
}

///|
/// 构造 Anthropic Messages 请求体。max_tokens 必填，缺省 4096。
pub fn build_anthropic_body(request : ChatRequest, model : String) -> Json {
  let system = StringBuilder()
  let messages : Array[Json] = []
  for message in request.messages {
    let role = msg_role(message)
    let text = msg_text(message)
    if role == "system" {
      if system.to_string() != "" {
        system.write_string("\n")
      }
      system.write_string(text)
    } else if role == "tool" {
      messages.push(
        Json::object({
          "role": Json::string("user"),
          "content": Json::array([
            Json::object({
              "type": Json::string("tool_result"),
              "tool_use_id": Json::string(msg_tool_call_id(message)),
              "content": Json::string(text),
            }),
          ]),
        }),
      )
    } else {
      let calls = msg_tool_calls(message)
      if calls.length() == 0 {
        messages.push(
          Json::object({
            "role": Json::string(
              if role == "assistant" {
                "assistant"
              } else {
                "user"
              },
            ),
            "content": Json::string(text),
          }),
        )
      } else {
        let blocks : Array[Json] = []
        if text != "" {
          blocks.push(
            Json::object({
              "type": Json::string("text"),
              "text": Json::string(text),
            }),
          )
        }
        for (id, name, args) in calls {
          let input = @json.parse(args) catch { _ => Json::object(Map([])) }
          blocks.push(
            Json::object({
              "type": Json::string("tool_use"),
              "id": Json::string(id),
              "name": Json::string(name),
              "input": input,
            }),
          )
        }
        messages.push(
          Json::object({
            "role": Json::string("assistant"),
            "content": Json::array(blocks),
          }),
        )
      }
    }
  }
  let max_tokens = match request.max_tokens {
    Some(value) => value.to_double()
    None => 4096.0
  }
  let fields : Map[String, Json] = Map([
    ("model", Json::string(model)),
    ("max_tokens", Json::number(max_tokens)),
    ("messages", Json::array(messages)),
  ])
  let system_text = system.to_string()
  if system_text != "" {
    fields["system"] = Json::string(system_text)
  }
  if request.tools.length() > 0 {
    let tools : Array[Json] = []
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
        entry["input_schema"] = match func.get("parameters") {
          Some(value) => value
          None =>
            Json::object({
              "type": Json::string("object"),
              "properties": Json::object(Map([])),
            })
        }
        tools.push(Json::object(entry))
      }
    }
    if tools.length() > 0 {
      fields["tools"] = Json::array(tools)
    }
  }
  match request.temperature {
    Some(value) => fields["temperature"] = Json::number(value)
    None => ()
  }
  if request.stream {
    fields["stream"] = Json::boolean(true)
  }
  Json::object(fields)
}

///|
/// 解析 Anthropic 非流式响应为 `ChatResult`。
pub fn parse_anthropic_reply(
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
  let blocks = match map.get("content") {
    Some(Array(items)) => items
    _ =>
      raise LlmError::Upstream(
        message="上游响应缺少 content",
        status=0,
        retryable=false,
      )
  }
  let content = StringBuilder()
  let tool_calls : Array[Json] = []
  for block in blocks {
    let fields = json_map(block)
    match map_text(fields, "type") {
      "text" => content.write_string(map_text(fields, "text"))
      "tool_use" => {
        let args = match fields.get("input") {
          Some(value) => value.stringify()
          None => "{}"
        }
        tool_calls.push(
          openai_tool_call(
            map_text(fields, "id"),
            map_text(fields, "name"),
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
    match map_text(map, "stop_reason") {
      "max_tokens" => "length"
      "end_turn" | "stop_sequence" | "" => "stop"
      other => other
    }
  }
  let (input_tokens, output_tokens, estimated) = read_usage_named(
    body,
    prompt_text,
    text,
    input_key="input_tokens",
    output_key="output_tokens",
  )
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
/// Anthropic SSE 事件 → OpenAI 形状分片；None 表示跳过该事件。
pub fn anthropic_stream_chunk(event : Json) -> Json? {
  let fields = json_map(event)
  match map_text(fields, "type") {
    "content_block_delta" => {
      let delta = json_map(map_value(fields, "delta"))
      match map_text(delta, "type") {
        "text_delta" => Some(openai_content_chunk(map_text(delta, "text")))
        "thinking_delta" =>
          Some(openai_reasoning_chunk(map_text(delta, "thinking")))
        "input_json_delta" =>
          Some(
            openai_tool_call_chunk(
              Json::object({
                "index": Json::number(0.0),
                "function": Json::object({
                  "arguments": Json::string(map_text(delta, "partial_json")),
                }),
              }),
            ),
          )
        _ => None
      }
    }
    "content_block_start" => {
      let block = json_map(map_value(fields, "content_block"))
      if map_text(block, "type") == "tool_use" {
        Some(
          openai_tool_call_chunk(
            Json::object({
              "index": Json::number(0.0),
              "id": Json::string(map_text(block, "id")),
              "type": Json::string("function"),
              "function": Json::object({
                "name": Json::string(map_text(block, "name")),
                "arguments": Json::string(""),
              }),
            }),
          ),
        )
      } else {
        None
      }
    }
    "message_delta" => {
      let delta = json_map(map_value(fields, "delta"))
      match map_text(delta, "stop_reason") {
        "" => None
        "max_tokens" => Some(openai_finish_chunk("length"))
        "tool_use" => Some(openai_finish_chunk("tool_calls"))
        _ => Some(openai_finish_chunk("stop"))
      }
    }
    _ => None
  }
}
