///|
/// MCP Streamable HTTP 客户端。
///
/// 协议要点（MCP 2024-11-05 的 HTTP 承载）：
/// - 所有请求 `POST <url>`，正文是一条 JSON-RPC 请求；
/// - 响应可能是 `application/json`（单个响应），也可能是
///   `text/event-stream`（一串 `data:` 行，取 id 匹配的那条）；
/// - `initialize` 的响应头里可能带 `Mcp-Session-Id`，之后每个请求都要带上；
/// - 通知（notification）没有 id，服务端通常回 202 / 空体。
pub struct McpHttpClient {
  url : String
  headers : Array[(String, String)]
  mut session_id : String
  mut next_id : Int32
}

///|
pub fn McpHttpClient::new(
  url : String,
  headers~ : Array[(String, String)] = [],
) -> McpHttpClient raise McpError {
  guard url != "" else { raise mcp_error("MCP HTTP url 不能为空") }
  { url, headers, session_id: "", next_id: 1, }
}

///|
fn McpHttpClient::http_headers_for(
  self : McpHttpClient,
  extra : Array[(String, String)],
) -> Map[@http.CaseInsensitiveString, String] {
  let out : Map[@http.CaseInsensitiveString, String] = Map([])
  out[@http.CaseInsensitiveString("content-type")] = "application/json"
  out[@http.CaseInsensitiveString("accept")] = "application/json, text/event-stream"
  for pair in self.headers {
    let (name, value) = pair
    out[@http.CaseInsensitiveString(name)] = value
  }
  for pair in extra {
    let (name, value) = pair
    out[@http.CaseInsensitiveString(name)] = value
  }
  out
}

///|
/// 从 HTTP 响应里取出与 `id` 匹配的 JSON-RPC 结果的内部类型。
priv enum HttpRpcOutcome {
  RpcOk(Json)
  RpcErr(String)
}

///|
/// 在 SSE 文本里找 id 匹配的响应。
fn find_rpc_in_sse(body : String, id : Int32) -> Json? {
  for raw_line in body.split("\n") {
    let line : String = raw_line.to_owned()
    let payload = match parse_sse_data(line) {
      Some(value) => value
      None => continue
    }
    let parsed = @json.parse(payload) catch { _ => continue }
    let fields = json_object(parsed)
    let matched = match fields.get("id") {
      Some(Number(value, ..)) => value.to_int() == id
      _ => false
    }
    if matched {
      return Some(parsed)
    }
  }
  None
}

///|
/// 取 `data:` 之后的内容；兼容 `data: {...}` 与 `data:{...}`。
fn parse_sse_data(line : String) -> String? {
  let trimmed = line.trim()
  if !trimmed.has_prefix("data:") {
    return None
  }
  Some(trimmed[5:].to_owned().trim().to_owned())
}

///|
/// POST 一条 JSON-RPC 请求，返回 `result`。
async fn McpHttpClient::post_request(
  self : McpHttpClient,
  method : String,
  params : Json,
) -> Json raise McpError {
  let id = self.next_id
  self.next_id = self.next_id + 1
  let envelope = Json::object({
    "jsonrpc": Json::string("2.0"),
    "id": Json::number(id.to_double()),
    "method": Json::string(method),
    "params": params,
  })
  let extra : Array[(String, String)] = []
  if self.session_id != "" {
    extra.push(("mcp-session-id", self.session_id))
  }
  let (response, data) = @http.post(
    self.url,
    envelope.stringify(),
    headers=self.http_headers_for(extra),
  ) catch {
    _ => raise mcp_error("MCP HTTP 请求失败：\{self.url}")
  }
  // initialize 的会话 id
  match response.headers.get(@http.CaseInsensitiveString("mcp-session-id")) {
    Some(value) => self.session_id = value
    None => ()
  }
  if response.code != 200 {
    raise mcp_error("MCP HTTP 返回 \{response.code}：\{method}")
  }
  let body = data.text() catch { _ => "" }
  let content_type = match
    response.headers.get(@http.CaseInsensitiveString("content-type")) {
    Some(value) => value
    None => ""
  }
  let message = if content_type.contains("text/event-stream") {
    match find_rpc_in_sse(body, id) {
      Some(value) => value
      None => raise mcp_error("MCP SSE 响应里没有 id=\{id} 的消息")
    }
  } else {
    @json.parse(body) catch {
      _ => raise mcp_error("MCP HTTP 响应不是合法 JSON")
    }
  }
  let fields = json_object(message)
  match fields.get("error") {
    Some(error) => raise mcp_error("MCP 错误：\{error.stringify()}")
    None => ()
  }
  match fields.get("result") {
    Some(result) => result
    None => raise mcp_error("MCP 响应缺少 result：\{method}")
  }
}

///|
/// 发一条通知（无 id）。
async fn McpHttpClient::post_notify(
  self : McpHttpClient,
  method : String,
  params : Json,
) -> Unit raise McpError {
  let envelope = Json::object({
    "jsonrpc": Json::string("2.0"),
    "method": Json::string(method),
    "params": params,
  })
  let extra : Array[(String, String)] = []
  if self.session_id != "" {
    extra.push(("mcp-session-id", self.session_id))
  }
  let _ = @http.post(
    self.url,
    envelope.stringify(),
    headers=self.http_headers_for(extra),
  ) catch {
    _ => raise mcp_error("MCP HTTP 通知失败：\{method}")
  }
}

///|
/// 初始化握手。
pub async fn McpHttpClient::initialize(
  self : McpHttpClient,
) -> Json raise McpError {
  let result = self.post_request(
    "initialize",
    Json::object({
      "protocolVersion": Json::string("2024-11-05"),
      "capabilities": Json::object(Map([])),
      "clientInfo": Json::object({
        "name": Json::string("yanxin"),
        "version": Json::string("0.1.0"),
      }),
    }),
  ) catch {
    e => raise e
  }
  self.post_notify("notifications/initialized", Json::null()) catch {
    _ => ()
  }
  result
}

///|
/// 拉取工具列表。
pub async fn McpHttpClient::list_tools(
  self : McpHttpClient,
) -> Array[Json] raise McpError {
  let result = self.post_request("tools/list", Json::object(Map([]))) catch {
    e => raise e
  }
  json_array(
    json_object(result).get("tools") |> Option::unwrap_or(Json::null()),
  )
}

///|
/// 调用一个工具。
pub async fn McpHttpClient::call_tool(
  self : McpHttpClient,
  name : String,
  args : Json,
) -> Json raise McpError {
  self.post_request(
    "tools/call",
    Json::object({ "name": Json::string(name), "arguments": args }),
  ) catch {
    e => raise e
  }
}
