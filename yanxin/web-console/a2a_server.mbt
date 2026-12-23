///|
/// A2A 服务端：把本机 Agent 暴露成 A2A 端点。
///
/// - `GET /.well-known/agent-card.json`：Agent Card；
/// - `POST /a2a`：JSON-RPC 2.0，支持 `message/send`（同步文本回复）。
///
/// 鉴权：机器调用不像浏览器那样带会话 Cookie，所以用共享 token
/// （`config.yml` 的 `a2a.token`，首次需要时自动生成）。控制台的
/// 「连接与模型」页会显示它，A2A 客户端用 `x-a2a-token` 头带上。

///|
/// 读 `a2a.token`；没有就生成一个并写回 config.yml。
pub async fn ensure_a2a_token(data_dir : String) -> String {
  let root = load_root(data_dir)
  let merged = root_map(root)
  let a2a = match merged.get("a2a") {
    Some(Object(inner)) => inner
    _ => Map([])
  }
  let existing = match a2a.get("token") {
    Some(String(value)) if value != "" => value
    _ => ""
  }
  if existing != "" {
    return existing
  }
  let token = random_token()
  a2a["token"] = Json::string(token)
  merged["a2a"] = Json::object(a2a)
  @config.save_yaml_file(config_path(data_dir), Json::object(merged)) catch {
    _ => return ""
  }
  token
}

///|
/// 32 位十六进制随机 token（sha256 前 32 位，足够当作共享密钥）。
fn random_token() -> String {
  match @env.rand(16) {
    Some(bytes) => @audit.sha256_hex(bytes)[:32].to_owned()
    None => @env.now().to_string()
  }
}

///|
/// 读当前 token（不生成）。
pub async fn read_a2a_token(data_dir : String) -> String {
  let root = load_root(data_dir)
  let merged = root_map(root)
  let a2a = match merged.get("a2a") {
    Some(Object(inner)) => inner
    _ => Map([])
  }
  match a2a.get("token") {
    Some(String(value)) => value
    _ => ""
  }
}

///|
/// 本机 Agent 的 Agent Card。
pub fn local_agent_card(app : ConsoleApp, base_url : String) -> Json {
  let cards : Array[(String, String)] = [
    (
      "chat", "和本机研心 Agent 对话：发一条文本，返回一条文本回复",
    ),
  ]
  let name = if app.data_dir != "" { "yanxin" } else { "yanxin" }
  @a2a.AgentCard::new(
    name,
    "研心 v1 控制台的 Agent（MoonBit native，支持 MCP / A2A 工具）",
    base_url,
    skills=cards,
  ).to_json()
}

///|
/// 处理一条 A2A JSON-RPC 请求；返回响应 JSON。
pub async fn handle_a2a_rpc(
  app : ConsoleApp,
  body_text : String,
  base_url : String,
) -> Json {
  let request = @json.parse(body_text) catch {
    _ =>
      return @a2a.error_envelope(
        Json::null(),
        -32700,
        "请求体不是合法 JSON",
      )
  }
  let fields = match request {
    Object(map) => map
    _ =>
      return @a2a.error_envelope(
        Json::null(),
        -32600,
        "请求体必须是对象",
      )
  }
  let id = match fields.get("id") {
    Some(value) => value
    None => Json::null()
  }
  let method = match fields.get("method") {
    Some(String(value)) => value
    _ => ""
  }
  let params = match fields.get("params") {
    Some(value) => value
    None => Json::object(Map([]))
  }
  // JSON-RPC 2.0 信封必须带 `"jsonrpc":"2.0"`；缺失或版本不对按 -32600 拒绝。
  let jsonrpc_ok = match fields.get("jsonrpc") {
    Some(String(value)) => value == "2.0"
    _ => false
  }
  if !jsonrpc_ok {
    return @a2a.error_envelope(id, -32600, "jsonrpc 必须为 \"2.0\"")
  }
  match method {
    "message/send" => {
      let text = @a2a.extract_request_text(params)
      if text == "" {
        return @a2a.error_envelope(id, -32602, "message 里没有文本 part")
      }
      let agent_id = first_agent_id(app)
      if agent_id == "" {
        return @a2a.error_envelope(
          id, -32000, "本机还没有 Agent，请先在控制台创建",
        )
      }
      // A2A 请求单开一个 TaskGroup，好让 MCP stdio 子进程随请求生灭。
      let reply_ref : Ref[String] = Ref("")
      let error_ref : Ref[String] = Ref("")
      @async.with_task_group(group => {
        let bundle = build_agent_tools(app, group, agent_id~)
        let outcome = stream_message(
          app.db,
          app.data_dir,
          agent_id,
          "a2a",
          text,
          fn(_chunk) {  },
          fn(_think) {  },
          tools=bundle.tools,
        ) catch {
          _ => {
            error_ref.val = "Agent 执行失败"
            return
          }
        }
        reply_ref.val = outcome.content
        (bundle.close)()
      })
      if error_ref.val != "" {
        return @a2a.error_envelope(id, -32000, error_ref.val)
      }
      let _ = base_url
      @a2a.result_envelope(id, @a2a.text_result(reply_ref.val))
    }
    "tasks/get" | "tasks/cancel" | "message/stream" =>
      @a2a.error_envelope(id, -32601, "本机暂不支持：" + method)
    _ => @a2a.error_envelope(id, -32601, "未知方法：" + method)
  }
}

///|
/// 取第一个 Agent 的 id（A2A 默认打到它身上）。
fn first_agent_id(app : ConsoleApp) -> String {
  let rows = table_rows(app.db, "SELECT id FROM agents ORDER BY id ASC LIMIT 1")
  match rows {
    [row, ..] => row.get_text(0)
    [] => ""
  }
}

///|
/// 从请求头推断对外可访问的 base_url（反代场景用 x-forwarded-proto）。
fn public_base_url(request : @http.Request) -> String {
  let host = header_value(request.headers, "host")
  let proto = match header_value(request.headers, "x-forwarded-proto") {
    "" => "https"
    value => value
  }
  if host == "" {
    proto + "://127.0.0.1"
  } else {
    proto + "://" + host
  }
}

///|
/// `GET /.well-known/agent-card.json`
async fn serve_agent_card(
  app : ConsoleApp,
  request : @http.Request,
  sc : @http.ServerConnection,
) -> Unit {
  let base = public_base_url(request)
  let card = local_agent_card(app, base)
  let headers : @http.Headers = Map([])
  headers[@http.CaseInsensitiveString("Content-Type")] = "application/json; charset=utf-8"
  headers[@http.CaseInsensitiveString("Access-Control-Allow-Origin")] = "*"
  sc.send_response(200, "OK", extra_headers=headers) catch {
    _ => return
  }
  sc.write(@utf8.encode(card.stringify())) catch {
    _ => ()
  }
  sc.end_response() catch {
    _ => ()
  }
  sc.close()
}

///|
/// `POST /a2a`：JSON-RPC 入口。鉴权接受 A2A token 或控制台会话。
async fn serve_a2a(
  app : ConsoleApp,
  request : @http.Request,
  sc : @http.ServerConnection,
) -> Unit {
  let token = ensure_a2a_token(app.data_dir) catch { _ => "" }
  let provided = header_value(request.headers, "x-a2a-token")
  let session_ok = match
    parse_cookie(header_value(request.headers, "cookie"), "yanxin_session") {
    Some(session) => app.auth.verify_session(session) catch { _ => false }
    None => false
  }
  // 空 token 绝不放行：生成/读取失败时机器调用一律 401，只有控制台会话例外。
  if !session_ok && (token == "" || provided != token) {
    send_simple_response(sc, 401, json_error("unauthorized").stringify())
    return
  }
  let body = read_request_body(sc)
  let base = public_base_url(request)
  let response = handle_a2a_rpc(app, body, base)
  let headers : @http.Headers = Map([])
  headers[@http.CaseInsensitiveString("Content-Type")] = "application/json; charset=utf-8"
  sc.send_response(200, "OK", extra_headers=headers) catch {
    _ => return
  }
  sc.write(@utf8.encode(response.stringify())) catch {
    _ => ()
  }
  sc.end_response() catch {
    _ => ()
  }
  sc.close()
}
