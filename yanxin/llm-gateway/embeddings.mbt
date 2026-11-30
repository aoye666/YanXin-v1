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
/// 带路由的 embeddings 调用。
pub async fn embeddings_with_route(
  config : GatewayConfig,
  key_lookup : (String) -> String,
  alias_name : String,
  input : Json,
) -> Json raise LlmError {
  let route = resolve_route(config, alias_name) catch {
    _ => raise LlmError::NoAdapter(model=alias_name)
  }
  let mut last_error : LlmError? = None
  for candidate in route.candidates {
    let (provider_name, model) = candidate
    let provider = find_provider(config, provider_name) catch { _ => continue }
    let key = key_lookup(provider.key_ref)
    let outcome = embeddings_once(
      provider.base_url,
      key,
      model,
      input,
      timeout_ms=config.governance.timeout_ms,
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
