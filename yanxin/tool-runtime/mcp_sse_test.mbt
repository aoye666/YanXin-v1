///|
/// T6：MCP 旧版 SSE 传输测试（假 SSE server，不访问外网）。

///|
fn sse_response(id : Json, method : String) -> Json {
  match method {
    "initialize" =>
      Json::object({
        "jsonrpc": Json::string("2.0"),
        "id": id,
        "result": Json::object({
          "protocolVersion": Json::string("2024-11-05"),
          "serverInfo": Json::object({ "name": Json::string("fake-sse") }),
        }),
      })
    "tools/list" =>
      Json::object({
        "jsonrpc": Json::string("2.0"),
        "id": id,
        "result": Json::object({
          "tools": Json::array([
            Json::object({
              "name": Json::string("echo"),
              "description": Json::string("回声"),
              "inputSchema": Json::object({ "type": Json::string("object") }),
            }),
          ]),
        }),
      })
    "tools/call" =>
      Json::object({
        "jsonrpc": Json::string("2.0"),
        "id": id,
        "result": Json::object({
          "content": Json::array([
            Json::object({ "type": Json::string("text"), "text": Json::string("ok") }),
          ]),
        }),
      })
    _ => Json::object({ "jsonrpc": Json::string("2.0"), "id": id })
  }
}

///|
/// 假 MCP SSE server：第一条连接是 SSE 常连（发 `event: endpoint`），
/// 后续连接是 POST `/message`，把 JSON-RPC 响应从 SSE 流推回去。
async fn fake_mcp_sse_server(server : @socket.TcpServer, steps : Int32) -> Unit {
  let (sse_tcp, _) = server.accept() catch { _ => return }
  let sse = @http.ServerConnection::new(sse_tcp)
  let _ = try {
    let _ = sse.read_request()
    ()
  } catch {
    _ => ()
  }
  let headers : Map[@http.CaseInsensitiveString, String] = Map([])
  headers[@http.CaseInsensitiveString("content-type")] = "text/event-stream"
  sse.send_response(200, "OK", extra_headers=headers) catch {
    _ => {
      sse.close()
      return
    }
  }
  sse.write(@utf8.encode("event: endpoint\ndata: /message\n\n")) catch {
    _ => {
      sse.close()
      return
    }
  }
  sse.flush() catch {
    _ => ()
  }
  for _step = 0; _step < steps; _step = _step + 1 {
    let (post_tcp, _) = server.accept() catch { _ => break }
    let sc = @http.ServerConnection::new(post_tcp)
    let _ = sc.read_request() catch {
      _ => {
        sc.close()
        continue
      }
    }
    let body = sc.read_all() catch { _ => @utf8.encode("") }
    let parsed = @json.parse(body.text() catch { _ => "" }) catch { _ => Json::null() }
    let fields = match parsed {
      Object(map) => map
      _ => Map([])
    }
    sc.send_response(202, "Accepted") catch {
      _ => {
        sc.close()
        continue
      }
    }
    sc.end_response() catch {
      _ => ()
    }
    sc.close()
    match fields.get("id") {
      Some(id) => {
        let method = match fields.get("method") {
          Some(String(value)) => value
          _ => ""
        }
        let reply = sse_response(id, method)
        sse.write(
          @utf8.encode("event: message\ndata: " + reply.stringify() + "\n\n"),
        ) catch {
          _ => break
        }
        sse.flush() catch {
          _ => ()
        }
      }
      None => ()
    }
  }
  sse.close()
  server.close()
}

///|
async test "mcp sse：endpoint 握手 + initialize / list_tools / call_tool / register" {
  let server = @socket.TcpServer(@socket.Addr::new(0x7F000001, 0))
  let port = server.addr.port()
  @async.with_task_group(group => {
    group.spawn_bg(no_wait=true, () => fake_mcp_sse_server(server, 5))
    @async.sleep(50)
    let client = @tool-runtime.McpSseClient::connect(
      "http://127.0.0.1:\{port}/sse",
    ) catch {
      error => fail(@tool-runtime.McpError::message(error))
    }
    assert_eq(client.endpoint(), "http://127.0.0.1:\{port}/message")
    let init = client.initialize() catch {
      error => fail(@tool-runtime.McpError::message(error))
    }
    assert_true(init.stringify().contains("fake-sse"))
    let registry = @tool-runtime.ToolRegistry::new()
    let count = @tool-runtime.register_mcp_sse_tools(registry, client, "sse") catch {
      error => fail(@tool-runtime.McpError::message(error))
    }
    assert_eq(count, 1)
    assert_true(registry.has("mcp.sse.echo"))
    let called = client.call_tool("echo", Json::object(Map([]))) catch {
      error => fail(@tool-runtime.McpError::message(error))
    }
    assert_true(called.stringify().contains("ok"))
    client.close()
  })
}

///|
test "mcp config：sse 传输解析与相对 endpoint 解析" {
  let root = @json.parse(
    #|{"mcp":{"servers":[{"name":"legacy","transport":"sse","url":"http://127.0.0.1:8080/sse","headers":{"authorization":"x"}}]}}
  ) catch {
    _ => fail("解析失败")
  }
  let servers = @tool-runtime.parse_mcp_servers(root)
  assert_eq(servers.length(), 1)
  assert_eq(servers[0].transport, "sse")
  assert_eq(servers[0].url, "http://127.0.0.1:8080/sse")
  assert_true(@tool-runtime.mcp_server_to_json(servers[0]).stringify().contains("\"transport\":\"sse\""))
  assert_eq(
    @tool-runtime.resolve_sse_endpoint("http://127.0.0.1:8080/sse", "/message"),
    "http://127.0.0.1:8080/message",
  )
  assert_eq(
    @tool-runtime.resolve_sse_endpoint("http://127.0.0.1:8080/sse", "message"),
    "http://127.0.0.1:8080/message",
  )
  assert_eq(
    @tool-runtime.resolve_sse_endpoint("http://127.0.0.1:8080/sse", "http://other/m"),
    "http://other/m",
  )
}
