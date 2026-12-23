///|
fn ops2_gateway_raw(key_ref : String) -> String {
  "{\"llm\":{\"providers\":[{\"name\":\"main\",\"base_url\":\"http://127.0.0.1:9000/v1\",\"key_ref\":\"" +
  key_ref +
  "\",\"models\":[\"gpt-4o-mini\"]}],\"models\":{\"default\":[{\"provider\":\"main\",\"model\":\"gpt-4o-mini\"}]}},\"gateway\":{\"host\":\"127.0.0.1\",\"port\":38100}}"
}

///|
async test "load_provider_keys：只读 vault，环境变量不覆盖" {
  let root = @fs.tmpdir(prefix="yanxin-ops2-gateway-")
  let stored = @web-console.store_api_key(root, "ops2_key", "vault-secret")
  assert_true(stored)
  @env.set_env_var("YANXIN_KEY_OPS2_KEY", "env-secret")
  @env.set_env_var("YANXIN_KEY", "global-secret")
  let raw = @json.parse(ops2_gateway_raw("ops2_key")) catch {
    _ => fail("测试网关配置不是合法 JSON")
  }
  let config = @llm-gateway.parse_gateway_config(raw) catch {
    _ => fail("测试网关配置无效")
  }
  let keys = load_provider_keys(config, root) catch {
    _ => {
      @env.unset_env_var("YANXIN_KEY_OPS2_KEY")
      @env.unset_env_var("YANXIN_KEY")
      fail("vault 已存 key，应当解析成功")
    }
  }
  assert_eq(keys.get("ops2_key"), Some("vault-secret"))
  @env.unset_env_var("YANXIN_KEY_OPS2_KEY")
  @env.unset_env_var("YANXIN_KEY")
  @fs.rmdir(root, recursive=true)
}

///|
async test "load_provider_keys：key 缺失即报 LlmError::Auth，不回落空串" {
  let root = @fs.tmpdir(prefix="yanxin-ops2-gateway-")
  @env.set_env_var("YANXIN_KEY_OPS2_MISSING", "env-secret")
  @env.set_env_var("YANXIN_KEY", "global-secret")
  let raw = @json.parse(ops2_gateway_raw("ops2_missing")) catch {
    _ => fail("测试网关配置不是合法 JSON")
  }
  let config = @llm-gateway.parse_gateway_config(raw) catch {
    _ => fail("测试网关配置无效")
  }
  let message = try {
    let _ = load_provider_keys(config, root)
    "NO_ERROR"
  } catch {
    error => @llm-gateway.LlmError::message(error)
  }
  @env.unset_env_var("YANXIN_KEY_OPS2_MISSING")
  @env.unset_env_var("YANXIN_KEY")
  assert_true(message.contains("缺少 provider 密钥"))
  assert_true(message.contains("ops2_missing"))
  assert_false(message.contains("env-secret"))
  @fs.rmdir(root, recursive=true)
}
