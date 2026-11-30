///|
test "错误分类与可重试判定" {
  let auth = @llm-gateway.error_from_status(401, "nope")
  assert_eq(auth.error_code(), "AUTH")
  assert_false(auth.retryable())
  let limited = @llm-gateway.error_from_status(
    429,
    "slow down",
    retry_after_ms=1500,
  )
  assert_eq(limited.error_code(), "RATE_LIMIT")
  assert_true(limited.retryable())
  match limited {
    RateLimit(retry_after_ms~, ..) => assert_eq(retry_after_ms, 1500)
    _ => fail("expected RateLimit")
  }
  let bad = @llm-gateway.error_from_status(400, "bad")
  assert_eq(bad.error_code(), "BAD_REQUEST")
  assert_false(bad.retryable())
  let server = @llm-gateway.error_from_status(503, "down")
  assert_eq(server.error_code(), "UPSTREAM")
  assert_true(server.retryable())
}

///|
test "token 估算对中英文分别处理" {
  assert_true(@llm-gateway.estimate_tokens("你好世界") >= 4)
  assert_true(@llm-gateway.estimate_tokens("hello world") >= 2)
  assert_eq(@llm-gateway.estimate_tokens(""), 0)
}

///|
test "usage 缺失时标记 estimated" {
  let (input, output, estimated) = @llm-gateway.read_usage(
    @json.parse("{}"),
    "你好",
    "世界你好",
  )
  assert_true(estimated)
  assert_true(input >= 2)
  assert_true(output >= 4)
}

///|
test "usage 存在时直接采用" {
  let (input, output, estimated) = @llm-gateway.read_usage(
    @json.parse("{\"usage\":{\"prompt_tokens\":11,\"completion_tokens\":22}}"),
    "x",
    "y",
  )
  assert_false(estimated)
  assert_eq(input, 11)
  assert_eq(output, 22)
}
