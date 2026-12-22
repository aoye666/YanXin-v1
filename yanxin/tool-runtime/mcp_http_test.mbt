///|
/// 假 MCP Streamable HTTP 服务端：处理 initialize / notifications / tools/list / tools/call。
async fn fake_mcp_http_server(server : @socket.TcpServer) -> Unit {
  for step = 0; step < 6; step = step + 1 {
    let (conn, _) = server.accept() catch { _ => return }
    let sc = @http.ServerConnection::new(conn)
    let request = sc.read_request() catch {
      _ => {
        sc.close()
        continue
      }
    }
    let body = sc.read_all() catch { _ => @utf8.encode("") }
    let text = body.text() catch { _ => "" }
    let parsed = @json.parse(text) catch { _ => Json::null() }
    let fields = match parsed {
      Object(map) => map
      _ => Map([])
    }
    let method = match fields.get("method") {
      Some(String(value)) => value
      _ => ""
    }
    let id = match fields.get("id") {
      Some(value) => value
      None => Json::null()
    }
    let headers : Map[@http.CaseInsensitiveString, String] = Map([])
    headers[@http.CaseInsensitiveString("content-type")] = "application/json"
    match method {
      "initialize" =>
        headers[@http.CaseInsensitiveString("mcp-session-id")] = "sess-1"
      _ => ()
    }
    sc.send_response(200, "OK", extra_headers=headers) catch {
      _ => {
        sc.close()
        continue
      }
    }
    let payload = match method {
      "initialize" =>
        @json.parse(
          "{\"jsonrpc\":\"2.0\",\"id\":1,\"result\":{\"protocolVersion\":\"2024-11-05\",\"serverInfo\":{\"name\":\"fake\"}}}",
        ) catch {
          _ => Json::null()
        }
      "tools/list" =>
        @json.parse(
          "{\"jsonrpc\":\"2.0\",\"id\":2,\"result\":{\"tools\":[{\"name\":\"echo\",\"description\":\"回声\",\"inputSchema\":{\"type\":\"object\"}}]}}",
        ) catch {
          _ => Json::null()
        }
      "tools/call" =>
        @json.parse(
          "{\"jsonrpc\":\"2.0\",\"id\":3,\"result\":{\"content\":[{\"type\":\"text\",\"text\":\"ok\"}]}}",
        ) catch {
          _ => Json::null()
        }
      _ => Json::object({ "jsonrpc": Json::string("2.0"), "id": id })
    }
    sc.write(@utf8.encode(payload.stringify())) catch {
      _ => ()
    }
    sc.end_response() catch {
      _ => ()
    }
    sc.close()
  }
  server.close()
}

///|
async test "mcp http：initialize 拿 session id，list_tools / call_tool 往返" {
  let server = @socket.TcpServer(@socket.Addr::new(0x7F000001, 0))
  let port = server.addr.port()
  let captured : Map[String, String] = Map([])
  @async.with_task_group(group => {
    group.spawn_bg(no_wait=true, () => fake_mcp_http_server(server))
    @async.sleep(50)
    let client = @tool-runtime.McpHttpClient::new(
      "http://127.0.0.1:\{port}/mcp",
    ) catch {
      _ => fail("创建客户端失败")
    }
    let init = client.initialize() catch {
      error => fail(@tool-runtime.McpError::message(error))
    }
    assert_true(init.stringify().contains("fake"))
    let tools = client.list_tools() catch {
      error => fail(@tool-runtime.McpError::message(error))
    }
    assert_eq(tools.length(), 1)
    assert_eq(@tool-runtime.arg_string(tools[0], "name"), "echo")
    let result = client.call_tool("echo", Json::object(Map([]))) catch {
      error => fail(@tool-runtime.McpError::message(error))
    }
    assert_true(result.stringify().contains("ok"))
    captured["session"] = client.session_id
  })
  assert_eq(captured.get("session"), Some("sess-1"))
}
