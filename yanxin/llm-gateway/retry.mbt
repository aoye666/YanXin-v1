///|
/// 带重试的路由调用（非流式）。
///
/// 只对可重试错误重试（`LlmError::retryable`）：每个候选 provider 最多
/// `max_attempts` 次，退避用 `backoff_ms`；不可重试错误直接换下一个候选。
pub async fn chat_with_retry(
  config : GatewayConfig,
  key_lookup : (String) -> String,
  alias_name : String,
  request : ChatRequest,
  max_attempts~ : Int32 = 2,
) -> ChatResult raise LlmError {
  let route = resolve_route(config, alias_name) catch {
    _ => raise LlmError::NoAdapter(model=alias_name)
  }
  let mut last_error : LlmError? = None
  for candidate in route.candidates {
    let (provider_name, model) = candidate
    let provider = find_provider(config, provider_name) catch { _ => continue }
    let key = key_lookup(provider.key_ref)
    let attempts = if max_attempts < 1 { 1 } else { max_attempts }
    for attempt = 0; attempt < attempts; attempt = attempt + 1 {
      let outcome = chat_once(
        provider.base_url,
        key,
        request,
        model,
        timeout_ms=config.governance.timeout_ms,
        protocol=provider.protocol,
      ) catch {
        error => {
          last_error = Some(error)
          let can_retry = LlmError::retryable(error)
          if can_retry && attempt + 1 < attempts {
            @async.sleep(backoff_ms(200, attempt))
            continue
          }
          break
        }
      }
      return outcome
    }
  }
  match last_error {
    Some(error) => raise error
    None => raise LlmError::NoAdapter(model=alias_name)
  }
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
