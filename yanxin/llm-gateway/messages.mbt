///|
/// OpenAI 形状消息的共享读取助手：各协议适配器都从 ChatRequest.messages
/// （OpenAI 形状）出发，这里统一取 role / 文本 / tool_calls，避免各写一份。

///|
/// Json → 对象 map；非对象给空 map。
fn json_map(value : Json) -> Map[String, Json] {
  match value {
    Object(map) => map
    _ => Map([])
  }
}

///|
/// 取对象里的字符串字段；缺失 / 非字符串给 ""。
fn map_text(map : Map[String, Json], key : String) -> String {
  match map.get(key) {
    Some(String(value)) => value
    _ => ""
  }
}

///|
/// 取对象里的数组字段；缺失 / 非数组给 []。
fn map_array(map : Map[String, Json], key : String) -> Array[Json] {
  match map.get(key) {
    Some(Array(items)) => items
    _ => []
  }
}

///|
/// 取对象字段；缺失给 Json::null()（便于继续 json_map）。
fn map_value(map : Map[String, Json], key : String) -> Json {
  match map.get(key) {
    Some(value) => value
    None => Json::null()
  }
}

///|
/// 消息的 role；非对象返回 ""。
fn msg_role(message : Json) -> String {
  map_text(json_map(message), "role")
}

///|
/// 消息的文本内容：content 可能是字符串，也可能是 [{type:"text",text}] 数组。
fn msg_text(message : Json) -> String {
  let fields = json_map(message)
  match fields.get("content") {
    Some(String(text)) => text
    Some(Array(parts)) => {
      let out = StringBuilder()
      for part in parts {
        out.write_string(map_text(json_map(part), "text"))
      }
      out.to_string()
    }
    _ => ""
  }
}

///|
/// assistant 消息里的 tool_calls → (id, name, arguments)。
/// arguments 统一成字符串（个别上游给对象）。
fn msg_tool_calls(message : Json) -> Array[(String, String, String)] {
  let out : Array[(String, String, String)] = []
  for call in map_array(json_map(message), "tool_calls") {
    let fields = json_map(call)
    let func = json_map(map_value(fields, "function"))
    let id = map_text(fields, "id")
    let name = map_text(func, "name")
    let args = match func.get("arguments") {
      Some(String(value)) => value
      Some(other) => other.stringify()
      None => ""
    }
    out.push((id, name, args))
  }
  out
}

///|
/// tool 消息的 tool_call_id。
fn msg_tool_call_id(message : Json) -> String {
  map_text(json_map(message), "tool_call_id")
}

///|
/// 统一成 OpenAI 形状的 tool_call JSON（各协议解析结果都归一到这）。
fn openai_tool_call(id : String, name : String, arguments : String) -> Json {
  Json::object({
    "id": Json::string(id),
    "type": Json::string("function"),
    "function": Json::object({
      "name": Json::string(name),
      "arguments": Json::string(arguments),
    }),
  })
}

///|
/// 内容增量 → OpenAI 形状流式分片（各协议 SSE 归一化用）。
fn openai_content_chunk(text : String) -> Json {
  Json::object({
    "choices": Json::array([
      Json::object({ "delta": Json::object({ "content": Json::string(text) }) }),
    ]),
  })
}

///|
/// 思维链增量 → OpenAI 形状分片（delta.reasoning_content）。
fn openai_reasoning_chunk(text : String) -> Json {
  Json::object({
    "choices": Json::array([
      Json::object({
        "delta": Json::object({ "reasoning_content": Json::string(text) }),
      }),
    ]),
  })
}

///|
/// 结束原因 → OpenAI 形状流式分片。
fn openai_finish_chunk(reason : String) -> Json {
  Json::object({
    "choices": Json::array([
      Json::object({
        "delta": Json::object(Map([])),
        "finish_reason": Json::string(reason),
      }),
    ]),
  })
}

///|
/// 工具调用增量 → OpenAI 形状流式分片（index 固定 0，单工具场景够用）。
fn openai_tool_call_chunk(call : Json) -> Json {
  Json::object({
    "choices": Json::array([
      Json::object({
        "delta": Json::object({ "tool_calls": Json::array([call]) }),
      }),
    ]),
  })
}
