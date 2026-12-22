///|
/// 构造 OpenAI 兼容的 embeddings 请求体。
///
/// `input` 可以是字符串或字符串数组，原样透传给上游。
pub fn build_embeddings_body(model : String, input : Json) -> Json {
  Json::object({ "model": Json::string(model), "input": input })
}

///|
/// 发起一次 embeddings 调用（非流式）。
pub async fn embeddings_once(
  base_url : String,
  api_key : String,
  model : String,
  input : Json,
  timeout_ms~ : Int32 = 60000,
) -> Json raise LlmError {
  let url = trim_base(base_url) + "/embeddings"
  let body = build_embeddings_body(model, input).stringify()
  let headers = json_headers(api_key)
  let outcome = http_post_json(url, headers, body, timeout_ms) catch {
    _ =>
      HttpOutcome::HttpFailed(
        LlmError::Upstream(
          message="HTTP 调用异常",
          status=0,
          retryable=true,
        ),
      )
  }
  let (status, text) = match outcome {
    HttpOutcome::HttpOk(code, text) => (code, text)
    HttpOutcome::HttpFailed(error) => raise error
  }
  if status != 200 {
    raise error_from_status(status, text)
  }
  @json.parse(text) catch {
    _ =>
      raise LlmError::Upstream(
        message="embedding 响应不是 JSON",
        status~,
        retryable=false,
      )
  }
}

///|
/// 带路由的 embeddings 调用，带归属：
/// 成功返回 (上游响应, 实际命中的 provider 名, 上游模型名)；
/// 失败抛 `RouteFailure`（含最后一次尝试的 provider / 模型）。
pub async fn embeddings_with_route_ex(
  config : GatewayConfig,
  key_lookup : (String) -> String,
  alias_name : String,
  input : Json,
) -> (Json, String, String) raise RouteFailure {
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
      let outcome = embeddings_once(
        provider.base_url,
        key,
        model,
        input,
        timeout_ms=config.governance.timeout_ms,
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
/// 带路由的 embeddings 调用。`embeddings_with_route_ex` 的薄封装，丢掉归属信息。
pub async fn embeddings_with_route(
  config : GatewayConfig,
  key_lookup : (String) -> String,
  alias_name : String,
  input : Json,
) -> Json raise LlmError {
  let (payload, _, _) = embeddings_with_route_ex(
    config, key_lookup, alias_name, input,
  ) catch {
    RouteFailure(error~, ..) => raise error
  }
  payload
}

///|
/// 从 embeddings 请求体里取 `model` 与 `input`。
pub fn parse_embeddings_request(body : Json) -> (String, Json) raise LlmError {
  let map = match body {
    Object(map) => map
    _ =>
      raise LlmError::Upstream(
        message="请求体不是对象",
        status=0,
        retryable=false,
      )
  }
  let model = match map.get("model") {
    Some(String(text)) => text
    _ =>
      raise LlmError::Upstream(
        message="缺少 model",
        status=0,
        retryable=false,
      )
  }
  let input = match map.get("input") {
    Some(value) => value
    None =>
      raise LlmError::Upstream(
        message="缺少 input",
        status=0,
        retryable=false,
      )
  }
  (model, input)
}
