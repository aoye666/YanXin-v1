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
/// 每个 provider 的最大尝试次数（至少 1）。
fn attempt_limit(config : GatewayConfig) -> Int32 {
  if config.governance.max_attempts < 1 {
    1
  } else {
    config.governance.max_attempts
  }
}

///|
/// vault 里没有该 provider 的 key：显式报认证错误，不用空 key 去碰上游。
fn missing_key_error(key_ref : String) -> LlmError {
  LlmError::Auth(message="缺少 provider 密钥：\{key_ref}（请先在 vault 配置）")
}

///|
/// 等当前 provider 的限流额度（配置了 `rate_limit` 才会等）。
async fn wait_provider_rate_limit(
  config : GatewayConfig,
  provider_name : String,
) -> Unit noraise {
  match config.limiters.get(provider_name) {
    Some(limiter) => limiter.acquire()
    None => ()
  }
}

///|
/// 带 key 解析的路由调用（非流式），带归属：
/// 成功返回 (结果, 实际命中的 provider 名, 上游模型名)；
/// 失败抛 `RouteFailure`（含最后一次尝试的 provider / 模型）。
///
/// 重试：每个候选最多 `governance.max_attempts` 次，仅可重试错误
/// （429 / 5xx / 超时 / 网络）退避后重试；退避基数为 `retry_base_ms`。
/// 每次实际上游调用前先过该 provider 的 `rate_limit`。
pub async fn chat_with_route_ex(
  config : GatewayConfig,
  key_lookup : (String) -> String,
  alias_name : String,
  request : ChatRequest,
) -> (ChatResult, String, String) raise RouteFailure {
  let route = resolve_route(config, alias_name) catch {
    _ =>
      raise RouteFailure::RouteFailure(
        error=LlmError::NoAdapter(model=alias_name),
        provider="",
        model=alias_name,
      )
  }
  let attempts = attempt_limit(config)
  let mut last : RouteFailure? = None
  for candidate in route.candidates {
    let (provider_name, model) = candidate
    let provider = find_provider(config, provider_name) catch { _ => continue }
    let key = key_lookup(provider.key_ref)
    if key == "" {
      last = Some(
        RouteFailure::RouteFailure(
          error=missing_key_error(provider.key_ref),
          provider=provider_name,
          model~,
        ),
      )
      continue
    }
    for attempt = 0; attempt < attempts; attempt = attempt + 1 {
      wait_provider_rate_limit(config, provider_name)
      let outcome = chat_once(
        provider.base_url,
        key,
        request,
        model,
        timeout_ms=config.governance.timeout_ms,
        protocol=provider.protocol,
      ) catch {
        error => {
          last = Some(
            RouteFailure::RouteFailure(error~, provider=provider_name, model~),
          )
          if LlmError::retryable(error) && attempt + 1 < attempts {
            @async.sleep(backoff_ms(config.governance.retry_base_ms, attempt))
            continue
          } else {
            break
          }
        }
      }
      return (outcome, provider_name, model)
    }
  }
  match last {
    Some(failure) => raise failure
    None =>
      raise RouteFailure::RouteFailure(
        error=LlmError::NoAdapter(model=alias_name),
        provider="",
        model=alias_name,
      )
  }
}

///|
/// 带 key 解析的路由调用（非流式）。`chat_with_route_ex` 的薄封装，丢掉归属信息。
pub async fn chat_with_route(
  config : GatewayConfig,
  key_lookup : (String) -> String,
  alias_name : String,
  request : ChatRequest,
) -> ChatResult raise LlmError {
  let (result, _, _) = chat_with_route_ex(
    config, key_lookup, alias_name, request,
  ) catch {
    RouteFailure(error~, ..) => raise error
  }
  result
}

///|
/// 带 key 解析的路由调用（流式，整体取回分片数组）。
/// 与 `chat_with_route_ex` 共享重试 / 限流 / key 校验语义。
pub async fn chat_with_route_stream(
  config : GatewayConfig,
  key_lookup : (String) -> String,
  alias_name : String,
  request : ChatRequest,
) -> Array[String] raise LlmError {
  let route = resolve_route(config, alias_name) catch {
    _ => raise LlmError::NoAdapter(model=alias_name)
  }
  let attempts = attempt_limit(config)
  let mut last_error : LlmError? = None
  for candidate in route.candidates {
    let (provider_name, model) = candidate
    let provider = find_provider(config, provider_name) catch { _ => continue }
    let key = key_lookup(provider.key_ref)
    if key == "" {
      last_error = Some(missing_key_error(provider.key_ref))
      continue
    }
    for attempt = 0; attempt < attempts; attempt = attempt + 1 {
      wait_provider_rate_limit(config, provider_name)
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
          if LlmError::retryable(error) && attempt + 1 < attempts {
            @async.sleep(backoff_ms(config.governance.retry_base_ms, attempt))
            continue
          } else {
            break
          }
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
