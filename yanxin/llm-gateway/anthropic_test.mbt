///|
test "anthropic 请求头：x-api-key + anthropic-version，无 Bearer" {
  let headers = @llm-gateway.anthropic_headers("sk-ant")
  assert_eq(
    headers.get(@http.CaseInsensitiveString("x-api-key")),
    Some("sk-ant"),
  )
  assert_eq(
    headers.get(@http.CaseInsensitiveString("anthropic-version")),
    Some("2023-06-01"),
  )
  assert_true(headers.get(@http.CaseInsensitiveString("authorization")) is None)
}

///|
test "anthropic 请求体：system 抽出 / max_tokens 缺省 4096 / tools→input_schema" {
  let request = @llm-gateway.ChatRequest::new("m").with_messages([
    chat_msg("system", "你是助手"),
    chat_msg("user", "你好"),
  ])
  let body = @llm-gateway.build_anthropic_body(request, "claude-sonnet-4")
  let map = match body {
    Object(map) => map
    _ => fail("body 不是对象")
  }
  assert_eq(map.get("system"), Some(Json::string("你是助手")))
  assert_eq(map.get("max_tokens"), Some(Json::number(4096.0)))
  let messages = match map.get("messages") {
    Some(Array(items)) => items
    _ => fail("缺少 messages")
  }
  // system 不进 messages
  assert_eq(messages.length(), 1)
  let first = match messages[0] {
    Object(fields) => fields
    _ => fail("messages[0] 不是对象")
  }
  assert_eq(first.get("role"), Some(Json::string("user")))
  // 显式 max_tokens 覆盖缺省
  let with_max : @llm-gateway.ChatRequest = { ..request, max_tokens: Some(64), }
  let body2 = @llm-gateway.build_anthropic_body(with_max, "m")
  let map2 = match body2 {
    Object(map) => map
    _ => fail("body 不是对象")
  }
  assert_eq(map2.get("max_tokens"), Some(Json::number(64.0)))
  // tools：function.parameters → input_schema
  let tooled : @llm-gateway.ChatRequest = {
    ..request,
    tools: [
      Json::object({
        "type": Json::string("function"),
        "function": Json::object({
          "name": Json::string("get_weather"),
          "parameters": Json::object({ "type": Json::string("object") }),
        }),
      }),
    ],
  }
  let body3 = @llm-gateway.build_anthropic_body(tooled, "m")
  let map3 = match body3 {
    Object(map) => map
    _ => fail("body 不是对象")
  }
  let tools = match map3.get("tools") {
    Some(Array(items)) => items
    _ => fail("缺少 tools")
  }
  let tool = match tools[0] {
    Object(fields) => fields
    _ => fail("tool 不是对象")
  }
  assert_eq(tool.get("name"), Some(Json::string("get_weather")))
  assert_true(tool.get("input_schema") is Some(_))
}

///|
test "anthropic 请求体：tool 结果→tool_result 块，assistant.tool_calls→tool_use 块" {
  let assistant = Json::object({
    "role": Json::string("assistant"),
    "content": Json::string("我来查"),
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
  let body = @llm-gateway.build_anthropic_body(request, "m")
  let messages = match body {
    Object(map) =>
      match map.get("messages") {
        Some(Array(items)) => items
        _ => fail("缺少 messages")
      }
    _ => fail("body 不是对象")
  }
  assert_eq(messages.length(), 2)
  let assistant_msg = match messages[0] {
    Object(fields) => fields
    _ => fail("messages[0] 不是对象")
  }
  assert_eq(assistant_msg.get("role"), Some(Json::string("assistant")))
  let blocks = match assistant_msg.get("content") {
    Some(Array(items)) => items
    _ => fail("assistant content 应为块数组")
  }
  assert_eq(blocks.length(), 2)
  let tool_use = match blocks[1] {
    Object(fields) => fields
    _ => fail("block 不是对象")
  }
  assert_eq(tool_use.get("type"), Some(Json::string("tool_use")))
  assert_eq(tool_use.get("id"), Some(Json::string("call_1")))
  assert_eq(
    tool_use.get("input"),
    Some(Json::object({ "city": Json::string("北京") })),
  )
  let tool_msg = match messages[1] {
    Object(fields) => fields
    _ => fail("messages[1] 不是对象")
  }
  // tool 结果归到 user 角色
  assert_eq(tool_msg.get("role"), Some(Json::string("user")))
  let result_blocks = match tool_msg.get("content") {
    Some(Array(items)) => items
    _ => fail("tool content 应为块数组")
  }
  let result_block = match result_blocks[0] {
    Object(fields) => fields
    _ => fail("block 不是对象")
  }
  assert_eq(result_block.get("type"), Some(Json::string("tool_result")))
  assert_eq(result_block.get("tool_use_id"), Some(Json::string("call_1")))
}

///|
test "anthropic 响应解析：text 拼接 / stop_reason 映射 / usage / tool_use 归一" {
  let body = @json.parse(
    "{\"content\":[{\"type\":\"text\",\"text\":\"你好\"},{\"type\":\"text\",\"text\":\"世界\"}],\"stop_reason\":\"end_turn\",\"usage\":{\"input_tokens\":5,\"output_tokens\":2}}",
  ) catch {
    _ => fail("fixture 解析失败")
  }
  let result = @llm-gateway.parse_anthropic_reply(body, "p") catch {
    error => fail(@llm-gateway.LlmError::message(error))
  }
  assert_eq(result.content, "你好世界")
  assert_eq(result.finish_reason, "stop")
  assert_eq(result.input_tokens, 5)
  assert_eq(result.output_tokens, 2)
  assert_false(result.estimated_tokens)
  let tooled = @json.parse(
    "{\"content\":[{\"type\":\"tool_use\",\"id\":\"toolu_1\",\"name\":\"get_weather\",\"input\":{\"city\":\"北京\"}}],\"stop_reason\":\"tool_use\"}",
  ) catch {
    _ => fail("fixture 解析失败")
  }
  let call_result = @llm-gateway.parse_anthropic_reply(tooled, "p") catch {
    error => fail(@llm-gateway.LlmError::message(error))
  }
  assert_eq(call_result.finish_reason, "tool_calls")
  assert_eq(call_result.tool_calls.length(), 1)
  let call = match call_result.tool_calls[0] {
    Object(fields) => fields
    _ => fail("tool_call 不是对象")
  }
  assert_eq(call.get("id"), Some(Json::string("toolu_1")))
  let func = match call.get("function") {
    Some(Object(fields)) => fields
    _ => fail("缺少 function")
  }
  assert_eq(func.get("arguments"), Some(Json::string("{\"city\":\"北京\"}")))
  // max_tokens → length
  let cut = @json.parse(
    "{\"content\":[{\"type\":\"text\",\"text\":\"半\"}],\"stop_reason\":\"max_tokens\"}",
  ) catch {
    _ => fail("fixture 解析失败")
  }
  let cut_result = @llm-gateway.parse_anthropic_reply(cut, "p") catch {
    error => fail(@llm-gateway.LlmError::message(error))
  }
  assert_eq(cut_result.finish_reason, "length")
  // 错误 / 缺 content 抛
  for
    bad in [
      "{\"type\":\"error\",\"error\":{\"message\":\"boom\"}}", "{\"stop_reason\":\"end_turn\"}",
    ] {
    let json = @json.parse(bad) catch { _ => fail("fixture 解析失败") }
    let outcome = try {
      let _ = @llm-gateway.parse_anthropic_reply(json, "p")
      "ok"
    } catch {
      _ => "err"
    }
    assert_eq(outcome, "err")
  }
}

///|
test "anthropic 流式事件归一：text_delta / message_delta / 无关事件跳过" {
  let delta = @json.parse(
    "{\"type\":\"content_block_delta\",\"delta\":{\"type\":\"text_delta\",\"text\":\"你\"}}",
  ) catch {
    _ => fail("fixture 解析失败")
  }
  let chunk = match @llm-gateway.anthropic_stream_chunk(delta) {
    Some(value) => value
    None => fail("text_delta 不应跳过")
  }
  assert_eq(@llm-gateway.delta_of(chunk).content, "你")
  let stop = @json.parse(
    "{\"type\":\"message_delta\",\"delta\":{\"stop_reason\":\"end_turn\"}}",
  ) catch {
    _ => fail("fixture 解析失败")
  }
  let finish = match @llm-gateway.anthropic_stream_chunk(stop) {
    Some(value) => value
    None => fail("message_delta 不应跳过")
  }
  assert_eq(@llm-gateway.delta_of(finish).finish_reason, "stop")
  let noise = @json.parse("{\"type\":\"message_start\"}") catch {
    _ => fail("fixture 解析失败")
  }
  assert_true(@llm-gateway.anthropic_stream_chunk(noise) is None)
}
