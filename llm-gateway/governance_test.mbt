///|
test "find_provider 命中与未命中" {
  let config = @llm-gateway.parse_gateway_config(
    @json.parse(
      (
        #|{"llm":{"providers":[{"name":"a","base_url":"http://a/v1","key_ref":"k","models":["m"]}],"models":{"default":[{"provider":"a","model":"m"}]}}}
      ),
    ),
  )
  let provider = @llm-gateway.find_provider(config, "a")
  assert_eq(provider.base_url, "http://a/v1")
  let code = try {
    let _ = @llm-gateway.find_provider(config, "missing")
    "none"
  } catch {
    error => @llm-gateway.LlmError::error_code(error)
  }
  assert_eq(code, "NO_ADAPTER")
}
