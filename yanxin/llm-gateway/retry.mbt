///|
/// 带重试的路由调用（非流式）。
///
/// 重试逻辑现在在真实调用路径 `chat_with_route` / `chat_with_route_ex` 里：
/// 只对可重试错误重试（`LlmError::retryable`），次数取 `governance.max_attempts`，
/// 退避基数是 `governance.retry_base_ms`；这里保留为薄封装，保证旧调用方也能用。
pub async fn chat_with_retry(
  config : GatewayConfig,
  key_lookup : (String) -> String,
  alias_name : String,
  request : ChatRequest,
) -> ChatResult raise LlmError {
  chat_with_route(config, key_lookup, alias_name, request)
}

///|
/// 校验请求的 model 是否为已配置别名（未知别名返回 false，由调用方给 400）。
pub fn has_model_alias(config : GatewayConfig, alias_name : String) -> Bool {
  if config.aliases.length() == 0 {
    return true
  }
  for entry in config.aliases {
    if entry.alias_name == alias_name {
      return true
    }
  }
  false
}
