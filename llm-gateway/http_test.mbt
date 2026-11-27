///|
test "模型列表含别名与上游模型" {
  let config = @llm-gateway.parse_gateway_config(
    @json.parse(
      (
        #|{"llm":{"providers":[{"name":"a","base_url":"http://a/v1","key_ref":"k","models":["m1","m2"]}],"models":{"default":[{"provider":"a","model":"m1"}]}}}
      ),
    ),
  )
  let payload = @llm-gateway.models_payload(config)
  let text = payload.stringify()
  assert_true(text.contains("\"default\""))
  assert_true(text.contains("\"m1\""))
  assert_true(text.contains("\"m2\""))
  assert_true(text.contains("\"owned_by\":\"a\""))
}

///|
test "解析 chat 请求体" {
  let body = @json.parse(
    (
      #|{"model":"default","messages":[{"role":"user","content":"hi"}],"stream":true}
    ),
  )
  let (model, messages, tools, stream) = @llm-gateway.parse_chat_request(body)
  assert_eq(model, "default")
  assert_eq(messages.length(), 1)
  assert_eq(tools.length(), 0)
  assert_true(stream)
}

///|
test "缺 model 报 BadRequest" {
  let code = try {
    let _ = @llm-gateway.parse_chat_request(@json.parse("{\"messages\":[]}"))
    "none"
  } catch {
    @llm-gateway.LlmError::_ as error =>
      @llm-gateway.LlmError::error_code(error)
    _ => "unknown"
  }
  assert_eq(code, "BAD_REQUEST")
}

///|
test "chat 响应体形状" {
  let result = @llm-gateway.ChatResult::new("你好")
  let payload = @llm-gateway.chat_payload(result, "default").stringify()
  assert_true(payload.contains("\"object\":\"chat.completion\""))
  assert_true(payload.contains("\"content\":\"你好\""))
  assert_true(payload.contains("\"total_tokens\":0"))
}

///|
test "流式 SSE 以 DONE 结束" {
  let sse = @llm-gateway.stream_sse(
    ["{\"content\":\"你\"}", "{\"content\":\"好\"}"],
    "default",
  )
  assert_true(sse.contains("data: "))
  assert_true(sse.has_suffix("data: [DONE]\n\n"))
}

///|
test "路径分发" {
  match @llm-gateway.classify_path("/v1/models") {
    Models => ()
    _ => fail("expected Models")
  }
  match @llm-gateway.classify_path("/v1/chat/completions") {
    ChatCompletions => ()
    _ => fail("expected ChatCompletions")
  }
  match @llm-gateway.classify_path("/v1/embeddings") {
    Embeddings => ()
    _ => fail("expected Embeddings")
  }
  match @llm-gateway.classify_path("/v2/unknown") {
    NotFound(path) => assert_eq(path, "/v2/unknown")
    _ => fail("expected NotFound")
  }
}
