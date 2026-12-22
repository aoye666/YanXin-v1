///|
test "gemini base 规范化：缺版本段补 /v1beta，已有版本段原样" {
  assert_eq(
    @llm-gateway.gemini_base("https://generativelanguage.googleapis.com"),
    "https://generativelanguage.googleapis.com/v1beta",
  )
  assert_eq(
    @llm-gateway.gemini_base("https://generativelanguage.googleapis.com/"),
    "https://generativelanguage.googleapis.com/v1beta",
  )
  assert_eq(
    @llm-gateway.gemini_base("https://x.example/v1beta"),
    "https://x.example/v1beta",
  )
  assert_eq(
    @llm-gateway.gemini_base("https://x.example/v1/"),
    "https://x.example/v1",
  )
}

///|
test "gemini chat URL：模型在路径里，流式换 streamGenerateContent" {
  assert_eq(
    @llm-gateway.gemini_chat_url("https://x.example", "gemini-2.0-flash"),
    "https://x.example/v1beta/models/gemini-2.0-flash:generateContent",
  )
  assert_eq(
    @llm-gateway.gemini_chat_url(
      "https://x.example/v1beta",
      "gemini-2.0-flash",
      stream=true,
    ),
    "https://x.example/v1beta/models/gemini-2.0-flash:streamGenerateContent?alt=sse",
  )
}

///|
test "gemini 请求头：x-goog-api-key，无 Bearer" {
  let headers = @llm-gateway.gemini_headers("goog-key")
  assert_eq(
    headers.get(@http.CaseInsensitiveString("x-goog-api-key")),
    Some("goog-key"),
  )
  assert_true(headers.get(@http.CaseInsensitiveString("authorization")) is None)
}

///|
test "gemini 请求体：contents 角色映射 / systemInstruction / generationConfig" {
  let request = @llm-gateway.ChatRequest::new("m").with_messages([
    chat_msg("system", "你是助手"),
    chat_msg("user", "你好"),
    chat_msg("assistant", "你好呀"),
  ])
  let request : @llm-gateway.ChatRequest = {
    ..request,
    max_tokens: Some(128),
    temperature: Some(0.7),
  }
  let body = @llm-gateway.build_gemini_body(request)
  let map = match body {
    Object(map) => map
    _ => fail("body 不是对象")
  }
  // 模型名不在 body（在 URL）
  assert_true(map.get("model") is None)
  let system = match map.get("systemInstruction") {
    Some(Object(fields)) => fields
    _ => fail("缺少 systemInstruction")
  }
  let system_parts = match system.get("parts") {
    Some(Array(items)) => items
    _ => fail("缺少 parts")
  }
  let system_part = match system_parts[0] {
    Object(fields) => fields
    _ => fail("part 不是对象")
  }
  assert_eq(system_part.get("text"), Some(Json::string("你是助手")))
  let contents = match map.get("contents") {
    Some(Array(items)) => items
    _ => fail("缺少 contents")
  }
  assert_eq(contents.length(), 2)
  let user = match contents[0] {
    Object(fields) => fields
    _ => fail("contents[0] 不是对象")
  }
  assert_eq(user.get("role"), Some(Json::string("user")))
  let model = match contents[1] {
    Object(fields) => fields
    _ => fail("contents[1] 不是对象")
  }
  // assistant → model
  assert_eq(model.get("role"), Some(Json::string("model")))
  let generation = match map.get("generationConfig") {
    Some(Object(fields)) => fields
    _ => fail("缺少 generationConfig")
  }
  assert_eq(generation.get("maxOutputTokens"), Some(Json::number(128.0)))
  assert_eq(generation.get("temperature"), Some(Json::number(0.7)))
}

///|
test "gemini 响应解析：parts 文本 / finishReason / usageMetadata / functionCall 归一" {
  let body = @json.parse(
    "{\"candidates\":[{\"content\":{\"parts\":[{\"text\":\"你好\"},{\"text\":\"世界\"}],\"role\":\"model\"},\"finishReason\":\"STOP\"}],\"usageMetadata\":{\"promptTokenCount\":4,\"candidatesTokenCount\":2}}",
  ) catch {
    _ => fail("fixture 解析失败")
  }
  let result = @llm-gateway.parse_gemini_reply(body, "p") catch {
    error => fail(@llm-gateway.LlmError::message(error))
  }
  assert_eq(result.content, "你好世界")
  assert_eq(result.finish_reason, "stop")
  assert_eq(result.input_tokens, 4)
  assert_eq(result.output_tokens, 2)
  assert_false(result.estimated_tokens)
  let tooled = @json.parse(
    "{\"candidates\":[{\"content\":{\"parts\":[{\"functionCall\":{\"name\":\"get_weather\",\"args\":{\"city\":\"北京\"}}}]},\"finishReason\":\"STOP\"}]}",
  ) catch {
    _ => fail("fixture 解析失败")
  }
  let call_result = @llm-gateway.parse_gemini_reply(tooled, "p") catch {
    error => fail(@llm-gateway.LlmError::message(error))
  }
  assert_eq(call_result.finish_reason, "tool_calls")
  assert_eq(call_result.tool_calls.length(), 1)
  let call = match call_result.tool_calls[0] {
    Object(fields) => fields
    _ => fail("tool_call 不是对象")
  }
  assert_eq(call.get("id"), Some(Json::string("call_0")))
  let func = match call.get("function") {
    Some(Object(fields)) => fields
    _ => fail("缺少 function")
  }
  assert_eq(func.get("name"), Some(Json::string("get_weather")))
  assert_eq(func.get("arguments"), Some(Json::string("{\"city\":\"北京\"}")))
  // MAX_TOKENS → length；缺 candidates / 错误对象抛
  let cut = @json.parse(
    "{\"candidates\":[{\"content\":{\"parts\":[{\"text\":\"半\"}]},\"finishReason\":\"MAX_TOKENS\"}]}",
  ) catch {
    _ => fail("fixture 解析失败")
  }
  let cut_result = @llm-gateway.parse_gemini_reply(cut, "p") catch {
    error => fail(@llm-gateway.LlmError::message(error))
  }
  assert_eq(cut_result.finish_reason, "length")
  for bad in ["{\"error\":{\"message\":\"boom\"}}", "{\"candidates\":[]}"] {
    let json = @json.parse(bad) catch { _ => fail("fixture 解析失败") }
    let outcome = try {
      let _ = @llm-gateway.parse_gemini_reply(json, "p")
      "ok"
    } catch {
      _ => "err"
    }
    assert_eq(outcome, "err")
  }
}

///|
test "gemini 模型发现解析：去 models/ 前缀，过滤不支持 generateContent 的" {
  let body = @json.parse(
    "{\"models\":[{\"name\":\"models/gemini-2.0-flash\",\"supportedGenerationMethods\":[\"generateContent\",\"countTokens\"]},{\"name\":\"models/embedding-001\",\"supportedGenerationMethods\":[\"embedContent\"]},{\"name\":\"models/gemini-2.0-pro\"}]}",
  ) catch {
    _ => fail("fixture 解析失败")
  }
  let ids = @llm-gateway.parse_gemini_model_ids(body)
  assert_eq(ids.length(), 2)
  assert_eq(ids[0], "gemini-2.0-flash")
  assert_eq(ids[1], "gemini-2.0-pro")
  let empty = @json.parse("{\"models\":[]}") catch {
    _ => fail("fixture 解析失败")
  }
  assert_eq(@llm-gateway.parse_gemini_model_ids(empty).length(), 0)
}

///|
test "gemini 流式分片归一：文本块 / 结束块 / 空块跳过" {
  let chunk = @json.parse(
    "{\"candidates\":[{\"content\":{\"parts\":[{\"text\":\"你\"}]}}]}",
  ) catch {
    _ => fail("fixture 解析失败")
  }
  let normalized = match @llm-gateway.gemini_stream_chunk(chunk) {
    Some(value) => value
    None => fail("文本块不应跳过")
  }
  assert_eq(@llm-gateway.delta_of(normalized).content, "你")
  let finish = @json.parse(
    "{\"candidates\":[{\"content\":{\"parts\":[]},\"finishReason\":\"STOP\"}]}",
  ) catch {
    _ => fail("fixture 解析失败")
  }
  let finish_chunk = match @llm-gateway.gemini_stream_chunk(finish) {
    Some(value) => value
    None => fail("结束块不应跳过")
  }
  assert_eq(@llm-gateway.delta_of(finish_chunk).finish_reason, "stop")
  let empty = @json.parse("{\"candidates\":[]}") catch {
    _ => fail("fixture 解析失败")
  }
  assert_true(@llm-gateway.gemini_stream_chunk(empty) is None)
}
