///|
fn cfg() -> @llm-gateway.GatewayConfig raise {
  @json.parse(
    (
      #|{
      #|  "llm": {
      #|    "providers": [
      #|      {"name": "a", "base_url": "http://a/v1", "key_ref": "k1", "models": ["m1"]},
      #|      {"name": "b", "base_url": "http://b/v1", "key_ref": "k2", "models": ["m2"]}
      #|    ],
      #|    "models": {
      #|      "default": [
      #|        {"provider": "a", "model": "m1"},
      #|        {"provider": "b", "model": "m2"}
      #|      ]
      #|    }
      #|  }
      #|}
    ),
  )
  |> @llm-gateway.parse_gateway_config
}

///|
test "别名解析为有序候选" {
  let route = @llm-gateway.resolve_route(cfg(), "default")
  assert_eq(route.alias_name, "default")
  assert_eq(route.candidates.length(), 2)
  let (first_provider, first_model) = route.candidates[0]
  assert_eq(first_provider, "a")
  assert_eq(first_model, "m1")
}

///|
test "未知别名报错" {
  try {
    let _ = @llm-gateway.resolve_route(cfg(), "missing")
    fail("expected RouteError")
  } catch {
    @llm-gateway.RouteError::RouteError(message~) =>
      assert_true(message.contains("missing"))
    _ => fail("unexpected error")
  }
}

///|
test "重试状态判定" {
  assert_true(@llm-gateway.is_retryable_status(429))
  assert_true(@llm-gateway.is_retryable_status(500))
  assert_true(@llm-gateway.is_retryable_status(503))
  assert_false(@llm-gateway.is_retryable_status(400))
  assert_false(@llm-gateway.is_retryable_status(401))
  assert_false(@llm-gateway.is_retryable_status(404))
}

///|
test "退避指数增长且有上限" {
  assert_eq(@llm-gateway.backoff_ms(100, 0), 100)
  assert_eq(@llm-gateway.backoff_ms(100, 1), 200)
  assert_eq(@llm-gateway.backoff_ms(100, 2), 400)
  assert_eq(@llm-gateway.backoff_ms(100, 10, cap=1000), 1000)
}
