///|
test "Protocol::parse：规范名 / 别名 / 未知回落" {
  assert_eq(
    @llm-gateway.Protocol::parse("openai"),
    @llm-gateway.Protocol::OpenAi,
  )
  assert_eq(
    @llm-gateway.Protocol::parse("openai-responses"),
    @llm-gateway.Protocol::OpenAiResponses,
  )
  assert_eq(
    @llm-gateway.Protocol::parse("responses"),
    @llm-gateway.Protocol::OpenAiResponses,
  )
  assert_eq(
    @llm-gateway.Protocol::parse("anthropic"),
    @llm-gateway.Protocol::Anthropic,
  )
  assert_eq(
    @llm-gateway.Protocol::parse("claude"),
    @llm-gateway.Protocol::Anthropic,
  )
  assert_eq(
    @llm-gateway.Protocol::parse("google"),
    @llm-gateway.Protocol::Google,
  )
  assert_eq(
    @llm-gateway.Protocol::parse("gemini"),
    @llm-gateway.Protocol::Google,
  )
  // 大小写 / 空白不敏感
  assert_eq(
    @llm-gateway.Protocol::parse("  Gemini "),
    @llm-gateway.Protocol::Google,
  )
  // 未知回落 openai（兼容旧配置）
  assert_eq(
    @llm-gateway.Protocol::parse("whatever"),
    @llm-gateway.Protocol::OpenAi,
  )
  assert_eq(@llm-gateway.Protocol::parse(""), @llm-gateway.Protocol::OpenAi)
}

///|
test "Protocol::name 与 parse 往返；is_known_protocol 拒未知" {
  for name in @llm-gateway.known_protocol_names() {
    assert_true(@llm-gateway.is_known_protocol(name))
    let proto = @llm-gateway.Protocol::parse(name)
    assert_eq(@llm-gateway.Protocol::name(proto), name)
  }
  assert_true(@llm-gateway.is_known_protocol("gemini"))
  assert_true(@llm-gateway.is_known_protocol("claude"))
  assert_false(@llm-gateway.is_known_protocol("whatever"))
  assert_false(@llm-gateway.is_known_protocol(""))
}
