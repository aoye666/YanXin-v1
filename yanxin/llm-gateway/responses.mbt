///|
/// OpenAI Responses（新协议）适配器：POST {base}/responses。
/// 与 Chat Completions 的差异：
/// - 请求：messages → input items；system → developer；max_tokens → max_output_tokens；
///   tools 从 {type:function, function:{...}} 拍平成 {type:function, name, ...}
/// - 响应：choices → output items（message/output_text 与 function_call）；
///   usage 字段名是 input_tokens / output_tokens
/// - 流式：带 type 的事件流（response.output_text.delta 等）

///|
/// 一条 Responses message item。
fn responses_message_item(role : String, text : String) -> Json {
  Json::object({
    "type": Json::string("message"),
    "role": Json::string(if role == "" { "user" } else { role }),
    "content": Json::string(text),
  })
}

///|
/// 构造 Responses 请求体。
pub fn build_responses_body(request : ChatRequest, model : String) -> Json {
  let input : Array[Json] = []
  for message in request.messages {
    let role = msg_role(message)
    let text = msg_text(message)
    if role == "system" || role == "developer" {
      input.push(responses_message_item("developer", text))
    } else if role == "tool" {
      input.push(
        Json::object({
          "type": Json::string("function_call_output"),
          "call_id": Json::string(msg_tool_call_id(message)),
          "output": Json::string(text),
        }),
      )
    } else {
      let calls = msg_tool_calls(message)
      if calls.length() == 0 {
        input.push(responses_message_item(role, text))
      } else {
        if text != "" {
          input.push(responses_message_item(role, text))
        }
        for (id, name, args) in calls {
          input.push(
            Json::object({
              "type": Json::string("function_call"),
              "call_id": Json::string(id),
              "name": Json::string(name),
              "arguments": Json::string(args),
            }),
          )
        }
      }
    }
  }
  let fields : Map[String, Json] = Map([
    ("model", Json::string(model)),
    ("input", Json::array(input)),
  ])
  if request.tools.length() > 0 {
    let tools : Array[Json] = []
    for tool in request.tools {
      let func = json_map(map_value(json_map(tool), "function"))
      if map_text(func, "name") != "" {
        let flat : Map[String, Json] = Map([
          ("type", Json::string("function")),
          ("name", Json::string(map_text(func, "name"))),
        ])
        match func.get("description") {
          Some(value) => flat["description"] = value
          None => ()
        }
        match func.get("parameters") {
          Some(value) => flat["parameters"] = value
          None => ()
        }
        tools.push(Json::object(flat))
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
  match request.max_tokens {
    Some(value) => fields["max_output_tokens"] = Json::number(value.to_double())
    None => ()
  }
  if request.stream {
    fields["stream"] = Json::boolean(true)
  }
  Json::object(fields)
}

///|
/// 解析 Responses 非流式响应为 `ChatResult`。
pub fn parse_responses_reply(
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
  let output = match map.get("output") {
    Some(Array(items)) => items
    _ =>
      raise LlmError::Upstream(
        message="上游响应缺少 output",
        status=0,
        retryable=false,
      )
  }
  if output.length() == 0 {
    raise LlmError::Upstream(
      message="上游响应 output 为空",
      status=0,
      retryable=false,
    )
  }
  let content = StringBuilder()
  let tool_calls : Array[Json] = []
  for item in output {
    let fields = json_map(item)
    match map_text(fields, "type") {
      "message" =>
        for part in map_array(fields, "content") {
          let part_fields = json_map(part)
          if map_text(part_fields, "type") == "output_text" {
            content.write_string(map_text(part_fields, "text"))
          }
        }
      "function_call" =>
        tool_calls.push(
          openai_tool_call(
            map_text(fields, "call_id"),
            map_text(fields, "name"),
            map_text(fields, "arguments"),
          ),
        )
      _ => ()
    }
  }
  let text = content.to_string()
  let finish = if tool_calls.length() > 0 {
    "tool_calls"
  } else {
    match map_text(map, "status") {
      "incomplete" => "length"
      _ => "stop"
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
/// Responses SSE 事件 → OpenAI 形状分片；None 表示跳过该事件。
pub fn responses_stream_chunk(event : Json) -> Json? {
  let fields = json_map(event)
  match map_text(fields, "type") {
    "response.output_text.delta" =>
      Some(openai_content_chunk(map_text(fields, "delta")))
    "response.reasoning_summary_text.delta" | "response.reasoning_text.delta" =>
      Some(openai_reasoning_chunk(map_text(fields, "delta")))
    "response.function_call_arguments.delta" =>
      Some(
        openai_tool_call_chunk(
          Json::object({
            "index": Json::number(0.0),
            "function": Json::object({
              "arguments": Json::string(map_text(fields, "delta")),
            }),
          }),
        ),
      )
    "response.output_item.done" => {
      let item = json_map(map_value(fields, "item"))
      if map_text(item, "type") == "function_call" {
        Some(
          openai_tool_call_chunk(
            Json::object({
              "index": Json::number(0.0),
              "id": Json::string(map_text(item, "call_id")),
              "type": Json::string("function"),
              "function": Json::object({
                "name": Json::string(map_text(item, "name")),
                "arguments": Json::string(""),
              }),
            }),
          ),
        )
      } else {
        None
      }
    }
    "response.completed" => Some(openai_finish_chunk("stop"))
    "response.incomplete" => Some(openai_finish_chunk("length"))
    _ => None
  }
}
