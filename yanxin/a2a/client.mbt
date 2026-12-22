///|
/// A2A 客户端：拉 Agent Card、发 `message/send`。
///
/// 只实现最小可用面：文本输入、文本输出、同步请求。流式（`message/stream`）
/// 与 push notification 暂不做，能力位如实报 `streaming: false`。

///|
/// 一次 A2A 调用的内部结果（把错误收敛成值，避免 async 闭包的错误类型外泄）。
priv enum A2aCall {
  CallOk(@http.Response, &@io.Data)
  CallFailed
}

///|
/// 一次 POST；错误收敛成枚举（非 raise），供 with_timeout_opt 使用。
async fn post_rpc(
  url : String,
  body : String,
  headers : Map[@http.CaseInsensitiveString, String],
) -> A2aCall noraise {
  let result = @http.post(url, body, headers~) catch {
    _ => return A2aCall::CallFailed
  }
  let (response, data) = result
  A2aCall::CallOk(response, data)
}

///|
/// 拉取远端 Agent Card。
pub async fn fetch_agent_card(base_url : String) -> AgentCard raise A2aError {
  let url = agent_card_url(base_url)
  let (response, data) = @http.get(url) catch {
    _ => raise a2a_error("拉取 Agent Card 失败：\{url}")
  }
  guard response.code == 200 else {
    raise a2a_error("Agent Card 返回 \{response.code}：\{url}")
  }
  let body = data.text() catch { _ => "" }
  let parsed = @json.parse(body) catch {
    _ => raise a2a_error("Agent Card 不是合法 JSON")
  }
  parse_agent_card(parsed)
}

///|
/// 生成一条 A2A user message（文本 part）。
pub fn build_user_message(text_value : String) -> Json {
  let part = Json::object({
    "kind": Json::string("text"),
    "text": Json::string(text_value),
  })
  Json::object({
    "role": Json::string("user"),
    "parts": Json::array([part]),
    "messageId": Json::string("msg-" + nonce()),
  })
}

///|
/// 简单的消息 id：时间戳 + 长度，够区分同一次会话内的请求。
fn nonce() -> String {
  @env.now().to_string()
}

///|
/// 发一条文本消息，返回远端回复的文本。
/// `token` 非空时带上 `x-a2a-token` 头（对端要求共享 token 鉴权）。
pub async fn send_message(
  base_url : String,
  text_value : String,
  token~ : String = "",
  timeout_ms~ : Int32 = 120000,
) -> String raise A2aError {
  let envelope = Json::object({
    "jsonrpc": Json::string("2.0"),
    "id": Json::number(1.0),
    "method": Json::string("message/send"),
    "params": Json::object({ "message": build_user_message(text_value) }),
  })
  let headers : Map[@http.CaseInsensitiveString, String] = Map([])
  headers[@http.CaseInsensitiveString("content-type")] = "application/json"
  if token != "" {
    headers[@http.CaseInsensitiveString("x-a2a-token")] = token
  }
  let outcome : A2aCall? = @async.with_timeout_opt(timeout_ms, () => {
    post_rpc(rpc_url(base_url), envelope.stringify(), headers)
  }) catch {
    _ => None
  }
  let (response, data) = match outcome {
    Some(A2aCall::CallOk(response, data)) => (response, data)
    Some(A2aCall::CallFailed) =>
      raise a2a_error("A2A 请求失败：\{base_url}")
    None => raise a2a_error("A2A 请求超时：\{base_url}")
  }
  let body = data.text() catch { _ => "" }
  guard response.code == 200 else {
    raise a2a_error("A2A 返回 \{response.code}：\{body}")
  }
  let parsed = @json.parse(body) catch {
    _ => raise a2a_error("A2A 响应不是合法 JSON")
  }
  let fields = obj(parsed)
  match fields.get("error") {
    Some(error) => raise a2a_error("A2A 错误：\{error.stringify()}")
    None => ()
  }
  let result = match fields.get("result") {
    Some(value) => value
    None => raise a2a_error("A2A 响应缺少 result")
  }
  extract_text(result)
}

///|
/// 按 `config.yml` 里的远端 Agent 记录发消息（自动带上该 Agent 的 token）。
/// 控制台注册 A2A 工具时应走这里，而不是只传 base_url。
pub async fn send_agent_message(
  agent : A2aAgentConfig,
  text_value : String,
  timeout_ms~ : Int32 = 120000,
) -> String raise A2aError {
  send_message(
    agent.base_url,
    text_value,
    token=agent.token,
    timeout_ms=timeout_ms,
  )
}

///|
/// 构造一条 `message/send` 的 JSON-RPC 响应（服务端用）。
pub fn result_envelope(id : Json, result : Json) -> Json {
  Json::object({ "jsonrpc": Json::string("2.0"), "id": id, "result": result })
}

///|
/// 构造 JSON-RPC 错误响应。
pub fn error_envelope(id : Json, code : Int32, message : String) -> Json {
  Json::object({
    "jsonrpc": Json::string("2.0"),
    "id": id,
    "error": Json::object({
      "code": Json::number(code.to_double()),
      "message": Json::string(message),
    }),
  })
}

///|
/// 把一段文本包成 A2A Message 结果（服务端返回用）。
pub fn text_result(text_value : String) -> Json {
  Json::object({
    "kind": Json::string("message"),
    "role": Json::string("agent"),
    "messageId": Json::string("reply-" + nonce()),
    "parts": Json::array([
      Json::object({
        "kind": Json::string("text"),
        "text": Json::string(text_value),
      }),
    ]),
  })
}

///|
/// 从 `message/send` 的 params 里取用户文本（拼所有 text part）。
pub fn extract_request_text(params : Json) -> String {
  let fields = obj(params)
  let message = obj(fields.get("message") |> Option::unwrap_or(Json::null()))
  let out = StringBuilder()
  for part in arr(message, "parts") {
    let part_fields = obj(part)
    match part_fields.get("text") {
      Some(String(value)) => out.write_string(value)
      _ => ()
    }
  }
  out.to_string()
}
