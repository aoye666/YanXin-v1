///|
/// HTTP 处理结果。
pub struct HttpResult {
  status : Int32
  body : String
  content_type : String
  set_cookie : String?
}

///|
pub fn HttpResult::new(
  status : Int32,
  body : String,
  content_type~ : String = "application/json; charset=utf-8",
  set_cookie~ : String? = None,
) -> HttpResult {
  { status, body, content_type, set_cookie, }
}

///|
/// 控制台首页 JS（内嵌，无外链）。
pub fn app_js() -> String {
  "const $ = (id) => document.getElementById(id);\n" +
  "async function api(path, options) {\n" +
  "  const response = await fetch(path, Object.assign({credentials:'same-origin', headers:{'Content-Type':'application/json'}}, options||{}));\n" +
  "  return await response.json();\n" +
  "}\n" +
  "document.querySelectorAll('.nav li').forEach((item) => {\n" +
  "  item.addEventListener('click', async () => {\n" +
  "    const page = item.dataset.page;\n" +
  "    const content = $('content');\n" +
  "    content.textContent = '加载中…';\n" +
  "    const result = await api('/api/' + (page === 'overview' ? 'overview' : page));\n" +
  "    content.textContent = JSON.stringify(result, null, 2);\n" +
  "  });\n" +
  "});\n"
}

///|
fn method_text(meth : @http.RequestMethod) -> String {
  match meth {
    Get => "GET"
    Post => "POST"
    Put => "PUT"
    Delete => "DELETE"
    Patch => "PATCH"
    _ => "GET"
  }
}

///|
fn header_value(headers : @http.Headers, name : String) -> String {
  match headers.get(@http.CaseInsensitiveString(name)) {
    Some(value) => value
    None => ""
  }
}

///|
/// 纯 HTTP 请求处理（便于单测，不含网络）。
pub fn handle_http_request(
  app : ConsoleApp,
  method : String,
  path : String,
  headers : @http.Headers,
  body_text : String,
) -> HttpResult raise ConsoleError {
  if path == "/" || path == "/index.html" {
    return HttpResult::new(
      200,
      render_shell(),
      content_type="text/html; charset=utf-8",
    )
  }
  if path == "/app.js" {
    return HttpResult::new(
      200,
      app_js(),
      content_type="application/javascript; charset=utf-8",
    )
  }
  if path.has_prefix("/api/") {
    let body = @json.parse(body_text) catch { _ => Json::null() }
    let result = handle_api(
      app,
      method,
      path,
      body,
      cookie=header_value(headers, "cookie"),
      csrf=header_value(headers, "x-csrf-token"),
    ) catch {
      _ => ApiResult::new(500, json_error("internal_error"))
    }
    return HttpResult::new(
      result.status,
      result.body.stringify(),
      set_cookie=result.set_cookie,
    )
  }
  HttpResult::new(404, json_error("not_found").stringify())
}

///|
async fn read_request_body(sc : @http.ServerConnection) -> String {
  let result : String? = @async.with_timeout_opt(1000, () => {
    let data = sc.read_all() catch { _ => return "" }
    data.text() catch {
      _ => ""
    }
  })
  match result {
    Some(value) => value
    None => ""
  }
}

///|
/// 发送一个简单 JSON 响应并关闭。
async fn send_simple_response(
  sc : @http.ServerConnection,
  status : Int32,
  body : String,
) -> Unit {
  let headers : @http.Headers = Map([])
  headers[@http.CaseInsensitiveString("Content-Type")] = "application/json; charset=utf-8"
  sc.send_response(status, "OK", extra_headers=headers) catch {
    _ => ()
  }
  sc.write(@utf8.encode(body)) catch {
    _ => ()
  }
  sc.end_response() catch {
    _ => ()
  }
  sc.close()
}

///|
/// SSE 端点：认证后发送 `text/event-stream`，先发 connected 再发心跳。
///
/// 第一版是骨架：真实日志 / 任务 / 聊天事件源待接入 `SseHub`。
async fn serve_sse(
  app : ConsoleApp,
  request : @http.Request,
  sc : @http.ServerConnection,
) -> Unit {
  let token = match
    parse_cookie(header_value(request.headers, "cookie"), "yanxin_session") {
    Some(value) => value
    None => {
      send_simple_response(sc, 401, json_error("unauthorized").stringify())
      return
    }
  }
  let valid = app.auth.verify_session(token) catch { _ => false }
  if !valid {
    send_simple_response(sc, 401, json_error("unauthorized").stringify())
    return
  }
  let headers : @http.Headers = Map([])
  headers[@http.CaseInsensitiveString("Content-Type")] = "text/event-stream"
  headers[@http.CaseInsensitiveString("Cache-Control")] = "no-cache"
  sc.send_response(200, "OK", extra_headers=headers) catch {
    _ => return
  }
  let channel = if request.path.contains("logs") {
    "logs"
  } else if request.path.contains("tasks") {
    "tasks"
  } else if request.path.contains("chat") {
    "chat"
  } else {
    "logs"
  }
  sc.write(
    @utf8.encode(
      format_sse(
        "connected",
        Json::object({ "channel": Json::string(channel) }),
      ),
    ),
  ) catch {
    _ => ()
  }
  for i = 0; i < 3; i = i + 1 {
    @async.sleep(50)
    sc.write(
      @utf8.encode(
        format_sse(
          "heartbeat",
          Json::object({ "n": Json::number(i.to_double()) }),
        ),
      ),
    ) catch {
      _ => break
    }
  }
  sc.end_response() catch {
    _ => ()
  }
  sc.close()
}

///|
/// WebSocket 终端端点：认证后升级为 WS，按 `{op, id?, data?}` 操作 TerminalBridge。
async fn serve_terminal_ws(
  app : ConsoleApp,
  request : @http.Request,
  sc : @http.ServerConnection,
) -> Unit {
  let token = match
    parse_cookie(header_value(request.headers, "cookie"), "yanxin_session") {
    Some(value) => value
    None => {
      send_simple_response(sc, 401, json_error("unauthorized").stringify())
      return
    }
  }
  let valid = app.auth.verify_session(token) catch { _ => false }
  if !valid {
    send_simple_response(sc, 401, json_error("unauthorized").stringify())
    return
  }
  let ws = @websocket.from_http_server(request, sc) catch { _ => return }
  defer ws.close()
  for ;; {
    let message = ws.recv() catch { _ => return }
    let text = message.read_all().text() catch { _ => continue }
    let payload = @json.parse(text) catch { _ => Json::null() }
    let op = body_string(payload, "op")
    let id = body_string(payload, "id")
    let result = match op {
      "spawn" =>
        app.terminal.spawn(cmd=body_string(payload, "cmd")) catch {
          _ => json_error("spawn_failed")
        }
      "input" => {
        app.terminal.write(id, body_string(payload, "data")) catch {
          _ => ()
        }
        json_ok(Json::boolean(true))
      }
      "read" => json_ok(Json::string(app.terminal.read(id) catch { _ => "" }))
      "close" => {
        app.terminal.close(id)
        json_ok(Json::boolean(true))
      }
      _ => json_error("unknown_op")
    }
    ws.send_text(result.stringify()) catch {
      _ => return
    }
  }
}

///|
/// 提供一次 HTTP 连接服务（测试与 accept 循环共用）。
pub async fn serve_once(app : ConsoleApp, server : @socket.TcpServer) -> Unit {
  let (conn, _addr) = server.accept() catch { _ => return }
  let sc = @http.ServerConnection::new(conn)
  let request = sc.read_request() catch {
    _ => {
      sc.close()
      return
    }
  }
  if request.path.has_prefix("/api/events/") {
    serve_sse(app, request, sc)
    return
  }
  if request.path.has_prefix("/ws/terminal") {
    serve_terminal_ws(app, request, sc)
    return
  }
  let body_text = match request.meth {
    Post => read_request_body(sc)
    Put => read_request_body(sc)
    Patch => read_request_body(sc)
    _ => ""
  }
  let result = handle_http_request(
    app,
    method_text(request.meth),
    request.path,
    request.headers,
    body_text,
  ) catch {
    _ => HttpResult::new(500, json_error("internal_error").stringify())
  }
  let response_headers : @http.Headers = Map([])
  for name, value in security_headers() {
    response_headers[@http.CaseInsensitiveString(name)] = value
  }
  response_headers[@http.CaseInsensitiveString("Content-Type")] = result.content_type
  if result.set_cookie is Some(value) {
    response_headers[@http.CaseInsensitiveString("Set-Cookie")] = value
  }
  sc.send_response(result.status, "OK", extra_headers=response_headers) catch {
    _ => ()
  }
  sc.write(@utf8.encode(result.body)) catch {
    _ => ()
  }
  sc.end_response() catch {
    _ => ()
  }
  sc.close()
}

///|
/// 控制台 HTTP 服务循环。
pub async fn serve(app : ConsoleApp, addr : @socket.Addr) -> Unit {
  let server = @socket.TcpServer(addr)
  for ;; {
    serve_once(app, server)
  }
}
