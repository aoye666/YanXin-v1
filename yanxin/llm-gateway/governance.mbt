///|
pub fn find_provider(
  config : GatewayConfig,
  name : String,
) -> ProviderConfig raise LlmError {
  for provider in config.providers {
    if provider.name == name {
      return provider
    }
  }
  raise LlmError::NoAdapter(model=name)
}

///|
/// 带 key 解析的路由调用（非流式）。
pub async fn chat_with_route(
  config : GatewayConfig,
  key_lookup : (String) -> String,
  alias_name : String,
  request : ChatRequest,
) -> ChatResult raise LlmError {
  let route = resolve_route(config, alias_name) catch {
    _ => raise LlmError::NoAdapter(model=alias_name)
  }
  let mut last_error : LlmError? = None
  for candidate in route.candidates {
    let (provider_name, model) = candidate
    let provider = find_provider(config, provider_name) catch { _ => continue }
    let key = key_lookup(provider.key_ref)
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
        continue
      }
    }
    return outcome
  }
  match last_error {
    Some(error) => raise error
    None => raise LlmError::NoAdapter(model=alias_name)
  }
}

///|
/// 带 key 解析的路由调用（流式）。
pub async fn chat_with_route_stream(
  config : GatewayConfig,
  key_lookup : (String) -> String,
  alias_name : String,
  request : ChatRequest,
) -> Array[String] raise LlmError {
  let route = resolve_route(config, alias_name) catch {
    _ => raise LlmError::NoAdapter(model=alias_name)
  }
  let mut last_error : LlmError? = None
  for candidate in route.candidates {
    let (provider_name, model) = candidate
    let provider = find_provider(config, provider_name) catch { _ => continue }
    let key = key_lookup(provider.key_ref)
    let outcome = chat_stream(
      provider.base_url,
      key,
      request,
      model,
      timeout_ms=config.governance.timeout_ms,
      protocol=provider.protocol,
    ) catch {
      error => {
        last_error = Some(error)
        continue
      }
    }
    return outcome
  }
  match last_error {
    Some(error) => raise error
    None => raise LlmError::NoAdapter(model=alias_name)
  }
}
