///|
/// MCP 旧版 SSE 传输客户端（MCP 2024-11-05 的 SSE transport）。
///
/// 与 `mcp_http.mbt`（Streamable HTTP）的差别：
/// - 客户端先 `GET <sse_url>`（Accept: text/event-stream）建立常连；
/// - 服务端在 SSE 流上先发 `event: endpoint` + `data: <post_url>` 告知回传地址；
/// - 之后每条 JSON-RPC 请求 `POST <post_url>`（通常回 202），响应与服务端通知
///   都从同一条 SSE 流以 `event: message` + `data: {...}` 推回来，按 `id` 匹配。
///
/// 不依赖外网；测试用假 SSE server 跑通完整握手与工具调用。
pub struct McpSseClient {
  sse_url : String
  post_url : String
  headers : Array[(String, String)]
  stream : @http.Client
  mut next_id : Int32
  mut closed : Bool
  events : Array[(String, Json)]
}

///|
fn sse_headers(
  headers : Array[(String, String)],
  accept : String,
) -> Map[@http.CaseInsensitiveString, String] {
  let out : Map[@http.CaseInsensitiveString, String] = Map([])
  out[@http.CaseInsensitiveString("accept")] = accept
  for pair in headers {
    let (name, value) = pair
    out[@http.CaseInsensitiveString(name)] = value
  }
  out
}

///|
/// 解析 SSE 的 `field: value` 行；兼容 `data:{...}` 与 `data: {...}`。
fn sse_field(line : String) -> (String, String)? {
  let trimmed = line.trim()
  match trimmed.find(":") {
    Some(index) =>
      if index == 0 {
        None
      } else {
        Some((
          trimmed[:index].to_owned(),
          trimmed[index + 1:].to_owned().trim().to_owned(),
        ))
      }
    None => None
  }
}

///|
/// 取 URL 的 scheme + host 部分（含端口），用于解析相对 endpoint。
fn origin_of(url : String) -> String {
  match url.find("://") {
    Some(idx) => {
      let rest = url[idx + 3:]
      match rest.find("/") {
        Some(slash) => url[:idx + 3 + slash].to_owned()
        None => url
      }
    }
    None => url
  }
}

///|
/// 把 `endpoint` 事件里给的回传地址解析成绝对 URL。
pub fn resolve_sse_endpoint(sse_url : String, endpoint : String) -> String {
  if endpoint.has_prefix("http://") || endpoint.has_prefix("https://") {
    return endpoint
  }
  if endpoint.has_prefix("/") {
    return origin_of(sse_url) + endpoint
  }
  let base = match sse_url.rev_find("/") {
    Some(idx) => sse_url[:idx + 1].to_owned()
    None => sse_url + "/"
  }
  base + endpoint
}

///|
/// 读一条完整的 SSE 事件（以空行结束），返回 `(event 名, data JSON)`。
async fn McpSseClient::next_message(
  self : McpSseClient,
) -> (String, Json)? raise McpError {
  let mut event_name = "message"
  let mut data = StringBuilder()
  let mut has_data = false
  for ;; {
    let line = @io.Reader::read_until(self.stream, "\n") catch {
      _ => return None
    }
    let text = match line {
      Some(value) => value.trim().to_owned()
      None => return None
    }
    if text == "" {
      if has_data {
        let parsed : Json? = try {
          Some(@json.parse(data.to_string()))
        } catch {
          _ => None
        }
        match parsed {
          Some(payload) => return Some((event_name, payload))
          None => ()
        }
        event_name = "message"
        data = StringBuilder()
        has_data = false
      }
      continue
    }
    match sse_field(text) {
      Some(("event", value)) => event_name = value
      Some(("data", value)) => {
        data.write_string(value)
        data.write_string("\n")
        has_data = true
      }
      _ => ()
    }
  }
  None
}

///|
/// 连接 SSE 端点，等待 `event: endpoint` 拿到 POST 地址。
pub async fn McpSseClient::connect(
  sse_url : String,
  headers~ : Array[(String, String)] = [],
) -> McpSseClient raise McpError {
  guard sse_url != "" else { raise mcp_error("MCP SSE url 不能为空") }
  let (response, client) = @http.get_stream(
    sse_url,
    headers=sse_headers(headers, "text/event-stream"),
  ) catch {
    _ => raise mcp_error("MCP SSE 连接失败：\{sse_url}")
  }
  guard response.code == 200 else {
    client.close()
    raise mcp_error("MCP SSE 返回 \{response.code}：\{sse_url}")
  }
  let mut endpoint = ""
  let mut event_name = ""
  let mut got_endpoint = false
  for ;; {
    let line = @io.Reader::read_until(client, "\n") catch {
      _ => None
    }
    let text = match line {
      Some(value) => value.trim().to_owned()
      None => ""
    }
    if text == "" {
      if got_endpoint && endpoint != "" {
        break
      }
      event_name = ""
      if line is None {
        break
      }
      continue
    }
    match sse_field(text) {
      Some(("event", value)) => {
        event_name = value
        if value == "endpoint" {
          got_endpoint = true
        }
      }
      Some(("data", value)) => {
        if event_name == "endpoint" {
          endpoint = value
          got_endpoint = true
        }
      }
      _ => ()
    }
  }
  if endpoint == "" {
    client.close()
    raise mcp_error("MCP SSE 未收到 endpoint 事件：\{sse_url}")
  }
  {
    sse_url,
    post_url: resolve_sse_endpoint(sse_url, endpoint),
    headers,
    stream: client,
    next_id: 1,
    closed: false,
    events: [],
  }
}

///|
/// SSE 流给出的 POST 地址（诊断用）。
pub fn McpSseClient::endpoint(self : McpSseClient) -> String {
  self.post_url
}

///|
/// 已收到的服务端通知（非请求响应的事件，诊断用）。
pub fn McpSseClient::events(self : McpSseClient) -> Array[(String, Json)] {
  self.events
}

///|
/// 从 SSE 流上等待与 `id` 匹配的 JSON-RPC 消息；通知先收进 `events`。
async fn McpSseClient::wait_response(
  self : McpSseClient,
  id : Int32,
) -> Json raise McpError {
  for ;; {
    let item = self.next_message() catch { _ => None }
    match item {
      Some((event_name, message)) => {
        let fields = match message {
          Object(map) => map
          _ => {
            self.events.push((event_name, message))
            continue
          }
        }
        let matched = match fields.get("id") {
          Some(Number(value, ..)) => value.to_int() == id
          _ => false
        }
        if matched {
          return message
        }
        self.events.push((event_name, message))
      }
      None => return Json::null()
    }
  }
  Json::null()
}

///|
/// POST 一条 JSON-RPC 请求，再从 SSE 流取同 id 的响应。
async fn McpSseClient::request(
  self : McpSseClient,
  method : String,
  params : Json,
  timeout_ms~ : Int32 = 15_000,
) -> Json raise McpError {
  guard !self.closed else { raise mcp_error("MCP SSE 客户端已关闭") }
  let id = self.next_id
  self.next_id = self.next_id + 1
  let envelope = Json::object({
    "jsonrpc": Json::string("2.0"),
    "id": Json::number(id.to_double()),
    "method": Json::string(method),
    "params": params,
  })
  let (response, _data) = @http.post(
    self.post_url,
    envelope.stringify(),
    headers=sse_headers(self.headers, "application/json"),
  ) catch {
    _ => raise mcp_error("MCP SSE POST 失败：\{self.post_url}")
  }
  guard response.code == 200 || response.code == 202 || response.code == 204 else {
    raise mcp_error("MCP SSE POST 返回 \{response.code}：\{method}")
  }
  let outcome = @async.with_timeout_opt(timeout_ms, () => {
    self.wait_response(id)
  }) catch {
    _ => None
  }
  let message = match outcome {
    Some(value) => value
    None => raise mcp_error("MCP SSE 等待响应超时（\{timeout_ms}ms）：\{method}")
  }
  match message {
    Null => raise mcp_error("MCP SSE 流已断开：\{method}")
    _ => ()
  }
  let fields = match message {
    Object(map) => map
    _ => raise mcp_error("MCP SSE 响应不是对象：\{method}")
  }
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
/// 初始化握手：initialize + notifications/initialized。
pub async fn McpSseClient::initialize(
  self : McpSseClient,
) -> Json raise McpError {
  let result = self.request(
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
  // 通知无 id，服务端通常回 202，不需要从 SSE 流取响应。
  let _ = try {
    let _ = @http.post(
      self.post_url,
      Json::object({
        "jsonrpc": Json::string("2.0"),
        "method": Json::string("notifications/initialized"),
        "params": Json::null(),
      }).stringify(),
      headers=sse_headers(self.headers, "application/json"),
    )
    ()
  } catch {
    _ => ()
  }
  result
}

///|
/// 拉取工具列表。
pub async fn McpSseClient::list_tools(
  self : McpSseClient,
) -> Array[Json] raise McpError {
  let result = self.request("tools/list", Json::object(Map([]))) catch {
    e => raise e
  }
  match result {
    Object(map) =>
      match map.get("tools") {
        Some(Array(tools)) => tools
        _ => []
      }
    _ => []
  }
}

///|
/// 调用一个工具。
pub async fn McpSseClient::call_tool(
  self : McpSseClient,
  name : String,
  args : Json,
) -> Json raise McpError {
  self.request(
    "tools/call",
    Json::object({ "name": Json::string(name), "arguments": args }),
  ) catch {
    e => raise e
  }
}

///|
/// 关闭 SSE 常连。
pub fn McpSseClient::close(self : McpSseClient) -> Unit {
  if !self.closed {
    self.closed = true
    self.stream.close()
  }
}

///|
/// 把 SSE MCP Server 的工具注册进统一注册表（名字前缀 `mcp.<server>.<tool>`）。
pub async fn register_mcp_sse_tools(
  registry : ToolRegistry,
  client : McpSseClient,
  server_name : String,
  risk~ : Risk = Read,
) -> Int32 raise McpError {
  let tools = client.list_tools() catch { e => raise e }
  let mut count = 0
  for tool in tools {
    let name = arg_string(tool, "name")
    if name == "" {
      continue
    }
    let description = arg_string(tool, "description")
    let parameters = match tool {
      Object(map) =>
        match map.get("inputSchema") {
          Some(schema) => schema.stringify()
          None => "{}"
        }
      _ => "{}"
    }
    let full_name = "mcp." + server_name + "." + name
    let handler : async (Json) -> Json = async fn(args) {
      client.call_tool(name, args) catch {
        _ => err_result("MCP SSE 工具调用失败：\{full_name}")
      }
    }
    registry.upsert(
      Tool::new(full_name, description, risk, handler, parameters~),
    )
    count = count + 1
  }
  count
}
