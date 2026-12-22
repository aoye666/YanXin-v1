///|
/// 把 `Headers`（大小写不敏感键）里需要的内容拼成 map。
fn json_headers(api_key : String) -> Map[@http.CaseInsensitiveString, String] {
  let headers : Map[@http.CaseInsensitiveString, String] = Map([])
  headers[@http.CaseInsensitiveString("content-type")] = "application/json"
  if api_key != "" {
    headers[@http.CaseInsensitiveString("authorization")] = "Bearer " + api_key
  }
  headers
}

///|
fn trim_base(url : String) -> String {
  if url.has_suffix("/") {
    url[:url.length() - 1].to_owned()
  } else {
    url
  }
}

///|
/// 构造 OpenAI 兼容的 chat 请求体。
pub fn build_chat_body(request : ChatRequest, model : String) -> Json {
  let fields : Map[String, Json] = Map([
    ("model", Json::string(model)),
    ("messages", Json::array(request.messages)),
  ])
  if request.tools.length() > 0 {
    fields["tools"] = Json::array(request.tools)
  }
  match request.temperature {
    Some(value) => fields["temperature"] = Json::number(value)
    None => ()
  }
  match request.max_tokens {
    Some(value) => fields["max_tokens"] = Json::number(value.to_double())
    None => ()
  }
  if request.stream {
    fields["stream"] = Json::boolean(true)
    // 让上游在最后一个分片里带 usage；没带时网关按估算记账。
    fields["stream_options"] = Json::object({
      "include_usage": Json::boolean(true),
    })
  }
  Json::object(fields)
}

///|
/// 解析非流式响应为 `ChatResult`。
pub fn parse_chat_response(
  body : Json,
  prompt_text : String,
) -> ChatResult raise LlmError {
  let map = match body {
    Object(map) => map
    _ =>
      raise LlmError::Upstream(
        message="上游响应不是对象",
        status=0,
        retryable=false,
      )
  }
  if map.get("error") is Some(error) {
    raise LlmError::Upstream(
      message="上游返回错误：\{error.stringify()}",
      status=0,
      retryable=false,
    )
  }
  let choices = match map.get("choices") {
    Some(Array(items)) => items
    _ =>
      raise LlmError::Upstream(
        message="上游响应缺少 choices",
        status=0,
        retryable=false,
      )
  }
  if choices.length() == 0 {
    raise LlmError::Upstream(
      message="上游响应 choices 为空",
      status=0,
      retryable=false,
    )
  }
  let choice = match choices[0] {
    Object(choice) => choice
    _ =>
      raise LlmError::Upstream(
        message="choices[0] 不是对象",
        status=0,
        retryable=false,
      )
  }
  let message = match choice.get("message") {
    Some(Object(message)) => message
    _ => Map([])
  }
  let content = match message.get("content") {
    Some(String(text)) => text
    _ => ""
  }
  let tool_calls = match message.get("tool_calls") {
    Some(Array(items)) => items
    _ => []
  }
  let finish_reason = match choice.get("finish_reason") {
    Some(String(reason)) => reason
    _ => ""
  }
  let (input_tokens, output_tokens, estimated) = read_usage(
    body, prompt_text, content,
  )
  {
    content,
    tool_calls,
    finish_reason,
    input_tokens,
    output_tokens,
    estimated_tokens: estimated,
  }
}

///|
/// 一次 HTTP 调用的内部结果：成功带 (status, body)，失败带错误。
priv enum HttpOutcome {
  HttpOk(Int32, String)
  HttpFailed(LlmError)
}

///|
async fn http_post_json(
  url : String,
  headers : Map[@http.CaseInsensitiveString, String],
  body : String,
  timeout_ms : Int32,
) -> HttpOutcome {
  let outcome = @async.with_timeout_opt(timeout_ms, () => {
    let (response, data) = @http.request(
      url,
      @http.RequestMethod::Post,
      headers,
      body,
    ) catch {
      _ =>
        return HttpOutcome::HttpFailed(
          LlmError::Upstream(
            message="网络请求失败：\{url}",
            status=0,
            retryable=true,
          ),
        )
    }
    HttpOutcome::HttpOk(response.code, data.text())
  })
  match outcome {
    Some(value) => value
    None =>
      HttpOutcome::HttpFailed(LlmError::Timeout(message="上游请求超时"))
  }
}

///|
/// 发起一次非流式 chat 调用。`protocol` 决定上游原生协议
/// （openai / openai-responses / anthropic / google），缺省 OpenAI 兼容。
pub async fn chat_once(
  base_url : String,
  api_key : String,
  request : ChatRequest,
  model : String,
  timeout_ms~ : Int32 = 60000,
  protocol~ : String = "openai",
) -> ChatResult raise LlmError {
  let adapter = adapter_for(Protocol::parse(protocol))
  let (url, headers, body) = adapter.chat_endpoint(
    base_url, api_key, request, model, false,
  )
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
  let parsed = @json.parse(text) catch {
    _ =>
      raise LlmError::Upstream(
        message="上游响应不是 JSON",
        status~,
        retryable=false,
      )
  }
  let prompt_text = Json::array(request.messages).stringify()
  adapter.parse_reply(parsed, prompt_text)
}

///|
/// 发起一次流式 chat 调用：返回归一化成 OpenAI 形状的 SSE 负载字符串列表
/// （已去掉 `[DONE]`；非 OpenAI 协议的事件会转成 OpenAI 分片，跳过无关事件）。
/// 上游非 200 或网络失败时抛 `LlmError`。
pub async fn chat_stream(
  base_url : String,
  api_key : String,
  request : ChatRequest,
  model : String,
  timeout_ms~ : Int32 = 60000,
  protocol~ : String = "openai",
) -> Array[String] raise LlmError {
  let adapter = adapter_for(Protocol::parse(protocol))
  let (url, headers, body) = adapter.chat_endpoint(
    base_url,
    api_key,
    request,
    model,
    true,
  )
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
  let out : Array[String] = []
  for payload in parse_sse_body(text) {
    match adapter.normalize_stream_payload(payload) {
      Some(value) => out.push(value)
      None => ()
    }
  }
  out
}
