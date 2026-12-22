///|
/// 构造一条 OpenAI 形状的消息（各协议测试共用）。
fn chat_msg(role : String, content : String) -> Json {
  Json::object({ "role": Json::string(role), "content": Json::string(content) })
}

///|
test "responses 请求体：input items / system→developer / max_output_tokens / tools 拍平" {
  let request = @llm-gateway.ChatRequest::new("m").with_messages([
    chat_msg("system", "你是助手"),
    chat_msg("user", "你好"),
  ])
  let request : @llm-gateway.ChatRequest = {
    ..request,
    max_tokens: Some(256),
    temperature: Some(0.5),
    tools: [
      Json::object({
        "type": Json::string("function"),
        "function": Json::object({
          "name": Json::string("get_weather"),
          "description": Json::string("查天气"),
          "parameters": Json::object({ "type": Json::string("object") }),
        }),
      }),
    ],
  }
  let body = @llm-gateway.build_responses_body(request, "gpt-5")
  let map = match body {
    Object(map) => map
    _ => fail("body 不是对象")
  }
  assert_eq(map.get("model"), Some(Json::string("gpt-5")))
  assert_eq(map.get("max_output_tokens"), Some(Json::number(256.0)))
  assert_eq(map.get("temperature"), Some(Json::number(0.5)))
  // 没有 chat/completions 的 messages / max_tokens 字段
  assert_true(map.get("messages") is None)
  assert_true(map.get("max_tokens") is None)
  let input = match map.get("input") {
    Some(Array(items)) => items
    _ => fail("缺少 input")
  }
  assert_eq(input.length(), 2)
  let first = match input[0] {
    Object(fields) => fields
    _ => fail("input[0] 不是对象")
  }
  assert_eq(first.get("role"), Some(Json::string("developer")))
  assert_eq(first.get("type"), Some(Json::string("message")))
  // tools 拍平：{type:function, name, ...}
  let tools = match map.get("tools") {
    Some(Array(items)) => items
    _ => fail("缺少 tools")
  }
  let tool = match tools[0] {
    Object(fields) => fields
    _ => fail("tool 不是对象")
  }
  assert_eq(tool.get("name"), Some(Json::string("get_weather")))
  assert_true(tool.get("function") is None)
}

///|
test "responses 请求体：tool 消息 → function_call_output，assistant.tool_calls → function_call" {
  let assistant = Json::object({
    "role": Json::string("assistant"),
    "content": Json::string(""),
    "tool_calls": Json::array([
      Json::object({
        "id": Json::string("call_1"),
        "type": Json::string("function"),
        "function": Json::object({
          "name": Json::string("get_weather"),
          "arguments": Json::string("{\"city\":\"北京\"}"),
        }),
      }),
    ]),
  })
  let request = @llm-gateway.ChatRequest::new("m").with_messages([
    assistant,
    Json::object({
      "role": Json::string("tool"),
      "tool_call_id": Json::string("call_1"),
      "content": Json::string("晴"),
    }),
  ])
  let body = @llm-gateway.build_responses_body(request, "gpt-5")
  let input = match body {
    Object(map) =>
      match map.get("input") {
        Some(Array(items)) => items
        _ => fail("缺少 input")
      }
    _ => fail("body 不是对象")
  }
  assert_eq(input.length(), 2)
  let call = match input[0] {
    Object(fields) => fields
    _ => fail("input[0] 不是对象")
  }
  assert_eq(call.get("type"), Some(Json::string("function_call")))
  assert_eq(call.get("call_id"), Some(Json::string("call_1")))
  assert_eq(call.get("name"), Some(Json::string("get_weather")))
  let output = match input[1] {
    Object(fields) => fields
    _ => fail("input[1] 不是对象")
  }
  assert_eq(output.get("type"), Some(Json::string("function_call_output")))
  assert_eq(output.get("call_id"), Some(Json::string("call_1")))
  assert_eq(output.get("output"), Some(Json::string("晴")))
}

///|
test "responses 响应解析：output_text 拼接 / usage / function_call 归一" {
  let body = @json.parse(
    "{\"status\":\"completed\",\"output\":[{\"type\":\"message\",\"content\":[{\"type\":\"output_text\",\"text\":\"你好\"},{\"type\":\"output_text\",\"text\":\"世界\"}]},{\"type\":\"function_call\",\"call_id\":\"call_1\",\"name\":\"get_weather\",\"arguments\":\"{\\\"city\\\":\\\"北京\\\"}\"}],\"usage\":{\"input_tokens\":7,\"output_tokens\":3}}",
  ) catch {
    _ => fail("fixture 解析失败")
  }
  let result = @llm-gateway.parse_responses_reply(body, "prompt") catch {
    error => fail(@llm-gateway.LlmError::message(error))
  }
  assert_eq(result.content, "你好世界")
  assert_eq(result.finish_reason, "tool_calls")
  assert_eq(result.input_tokens, 7)
  assert_eq(result.output_tokens, 3)
  assert_false(result.estimated_tokens)
  assert_eq(result.tool_calls.length(), 1)
  let call = match result.tool_calls[0] {
    Object(fields) => fields
    _ => fail("tool_call 不是对象")
  }
  assert_eq(call.get("id"), Some(Json::string("call_1")))
  let func = match call.get("function") {
    Some(Object(fields)) => fields
    _ => fail("缺少 function")
  }
  assert_eq(func.get("name"), Some(Json::string("get_weather")))
  assert_eq(func.get("arguments"), Some(Json::string("{\"city\":\"北京\"}")))
}

///|
test "responses 响应解析：纯文本 stop / incomplete→length / 错误与缺 output" {
  let text_only = @json.parse(
    "{\"status\":\"completed\",\"output\":[{\"type\":\"message\",\"content\":[{\"type\":\"output_text\",\"text\":\"好\"}]}]}",
  ) catch {
    _ => fail("fixture 解析失败")
  }
  let result = @llm-gateway.parse_responses_reply(text_only, "p") catch {
    error => fail(@llm-gateway.LlmError::message(error))
  }
  assert_eq(result.content, "好")
  assert_eq(result.finish_reason, "stop")
  assert_true(result.estimated_tokens)
  let incomplete = @json.parse(
    "{\"status\":\"incomplete\",\"output\":[{\"type\":\"message\",\"content\":[{\"type\":\"output_text\",\"text\":\"半\"}]}]}",
  ) catch {
    _ => fail("fixture 解析失败")
  }
  let cut = @llm-gateway.parse_responses_reply(incomplete, "p") catch {
    error => fail(@llm-gateway.LlmError::message(error))
  }
  assert_eq(cut.finish_reason, "length")
  // 错误对象 / 缺 output 都要抛
  for
    bad in [
      "{\"error\":{\"message\":\"boom\"}}", "{\"status\":\"completed\"}", "{\"output\":[]}",
    ] {
    let json = @json.parse(bad) catch { _ => fail("fixture 解析失败") }
    let outcome = try {
      let _ = @llm-gateway.parse_responses_reply(json, "p")
      "ok"
    } catch {
      _ => "err"
    }
    assert_eq(outcome, "err")
  }
}

///|
test "responses 流式事件归一：output_text.delta / completed / 无关事件跳过" {
  let delta = @json.parse(
    "{\"type\":\"response.output_text.delta\",\"delta\":\"你\"}",
  ) catch {
    _ => fail("fixture 解析失败")
  }
  let chunk = match @llm-gateway.responses_stream_chunk(delta) {
    Some(value) => value
    None => fail("delta 事件不应跳过")
  }
  let parsed = @llm-gateway.delta_of(chunk)
  assert_eq(parsed.content, "你")
  let done = @json.parse("{\"type\":\"response.completed\"}") catch {
    _ => fail("fixture 解析失败")
  }
  let finish = match @llm-gateway.responses_stream_chunk(done) {
    Some(value) => value
    None => fail("completed 不应跳过")
  }
  assert_eq(@llm-gateway.delta_of(finish).finish_reason, "stop")
  let noise = @json.parse("{\"type\":\"response.created\"}") catch {
    _ => fail("fixture 解析失败")
  }
  assert_true(@llm-gateway.responses_stream_chunk(noise) is None)
}
