///|
fn sample_config() -> Json raise {
  @json.parse(
    (
      #|{
      #|  "llm": {
      #|    "providers": [
      #|      {"name": "main", "base_url": "http://127.0.0.1:9000/v1", "key_ref": "openai_key", "models": ["gpt-4o-mini"]}
      #|    ],
      #|    "models": {
      #|      "default": [{"provider": "main", "model": "gpt-4o-mini"}]
      #|    },
      #|    "governance": {"max_attempts": 2, "timeout_ms": 3000, "max_concurrency": 2, "retry_base_ms": 100}
      #|  },
      #|  "gateway": {"host": "127.0.0.1", "port": 38100}
      #|}
    ),
  )
}

///|
test "解析合法网关配置" {
  let config = @llm-gateway.parse_gateway_config(sample_config())
  assert_eq(config.providers.length(), 1)
  assert_eq(config.providers[0].name, "main")
  assert_eq(config.providers[0].key_ref, "openai_key")
  assert_eq(config.aliases.length(), 1)
  assert_eq(config.aliases[0].alias_name, "default")
  assert_eq(config.aliases[0].candidates.length(), 1)
  assert_eq(config.governance.max_attempts, 2)
  assert_eq(config.governance.timeout_ms, 3000)
  assert_eq(config.listen_port, 38100)
  @llm-gateway.validate_references(config)
}

///|
test "拒绝明文密钥" {
  let raw = @json.parse(
    (
      #|{"llm": {"providers": [{"name": "main", "base_url": "http://x/v1", "key_ref": "sk-abcdefghijklmnopqrstuvwxyz0123456789abcd", "models": ["m"]}], "models": {"default": [{"provider": "main", "model": "m"}]}}}
    ),
  )
  try {
    let _ = @llm-gateway.parse_gateway_config(raw)
    fail("expected GatewayConfigError")
  } catch {
    @llm-gateway.GatewayConfigError::GatewayConfigError(path~, detail~) => {
      assert_true(path.contains("key_ref"))
      assert_true(detail.contains("明文"))
    }
    _ => fail("unexpected error")
  }
}

///|
test "拒绝引用不存在的 provider" {
  let raw = @json.parse(
    (
      #|{"llm": {"providers": [{"name": "main", "base_url": "http://x/v1", "key_ref": "k", "models": ["m"]}], "models": {"default": [{"provider": "ghost", "model": "m"}]}}}
    ),
  )
  let config = @llm-gateway.parse_gateway_config(raw)
  try {
    @llm-gateway.validate_references(config)
    fail("expected GatewayConfigError")
  } catch {
    @llm-gateway.GatewayConfigError::GatewayConfigError(detail~, ..) =>
      assert_true(detail.contains("ghost"))
    _ => fail("unexpected error")
  }
}

///|
test "缺字段给出字段路径" {
  let raw = @json.parse("{\"llm\": {\"providers\": [{\"name\": \"main\"}]}}")
  try {
    let _ = @llm-gateway.parse_gateway_config(raw)
    fail("expected GatewayConfigError")
  } catch {
    @llm-gateway.GatewayConfigError::GatewayConfigError(path~, ..) =>
      assert_true(path.contains("base_url"))
    _ => fail("unexpected error")
  }
}
