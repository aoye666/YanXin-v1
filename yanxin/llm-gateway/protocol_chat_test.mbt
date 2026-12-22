///|
/// 假上游：记录路径 / 鉴权头 / 请求体，按给定状态码与响应体应答一次。
async fn fake_protocol_upstream(
  server : @socket.TcpServer,
  captured : Map[String, String],
  status : Int32,
  reply : String,
) -> Unit {
  let (conn, _addr) = server.accept() catch { _ => return }
  let sc = @http.ServerConnection::new(conn)
  let request = sc.read_request() catch {
    _ => {
      sc.close()
      return
    }
  }
  captured["path"] = request.path
  let header = fn(name : String) -> String {
    match request.headers.get(@http.CaseInsensitiveString(name)) {
      Some(value) => value
      None => ""
    }
  }
  captured["auth"] = header("authorization")
  captured["x_api_key"] = header("x-api-key")
  captured["x_goog_api_key"] = header("x-goog-api-key")
  captured["anthropic_version"] = header("anthropic-version")
  let body = sc.read_all() catch { _ => @utf8.encode("") }
  captured["body"] = body.text() catch { _ => "" }
  let headers : Map[@http.CaseInsensitiveString, String] = Map([])
  headers[@http.CaseInsensitiveString("content-type")] = "application/json"
  sc.send_response(status, "OK", extra_headers=headers) catch {
    _ => ()
  }
  sc.write(@utf8.encode(reply)) catch {
    _ => ()
  }
  sc.end_response() catch {
    _ => ()
  }
  sc.close()
}

///|
async test "chat_once：openai-responses 走 POST /responses + Bearer，解析 output" {
  let server = @socket.TcpServer(@socket.Addr::new(0x7F000001, 0))
  let port = server.addr.port()
  let captured : Map[String, String] = Map([])
  let reply =
    #|{"status":"completed","output":[{"type":"message","content":[{"type":"output_text","text":"你好"}]}],"usage":{"input_tokens":6,"output_tokens":2}}
  @async.with_task_group(group => {
    group.spawn_bg(no_wait=true, () => {
      fake_protocol_upstream(server, captured, 200, reply)
    })
    @async.sleep(60)
    let request = @llm-gateway.ChatRequest::new("default").with_messages([
      chat_msg("user", "你好"),
    ])
    let result = @llm-gateway.chat_once(
      "http://127.0.0.1:\{port}/v1",
      "sk-test",
      request,
      "gpt-5",
      protocol="openai-responses",
    ) catch {
      error => fail(@llm-gateway.LlmError::message(error))
    }
    assert_eq(result.content, "你好")
    assert_eq(result.input_tokens, 6)
    assert_eq(result.output_tokens, 2)
  })
  assert_eq(captured.get("path"), Some("/v1/responses"))
  assert_eq(captured.get("auth"), Some("Bearer sk-test"))
  let body = captured.get("body").unwrap_or("")
  assert_true(body.contains("\"input\""))
  assert_true(body.contains("\"model\":\"gpt-5\""))
}

///|
async test "chat_once：anthropic 走 POST /messages + x-api-key，body 带 max_tokens" {
  let server = @socket.TcpServer(@socket.Addr::new(0x7F000001, 0))
  let port = server.addr.port()
  let captured : Map[String, String] = Map([])
  let reply =
    #|{"content":[{"type":"text","text":"你好"}],"stop_reason":"end_turn","usage":{"input_tokens":5,"output_tokens":2}}
  @async.with_task_group(group => {
    group.spawn_bg(no_wait=true, () => {
      fake_protocol_upstream(server, captured, 200, reply)
    })
    @async.sleep(60)
    let request = @llm-gateway.ChatRequest::new("default").with_messages([
      chat_msg("system", "你是助手"),
      chat_msg("user", "你好"),
    ])
    let result = @llm-gateway.chat_once(
      "http://127.0.0.1:\{port}",
      "sk-ant",
      request,
      "claude-sonnet-4",
      protocol="anthropic",
    ) catch {
      error => fail(@llm-gateway.LlmError::message(error))
    }
    assert_eq(result.content, "你好")
    assert_eq(result.finish_reason, "stop")
  })
  assert_eq(captured.get("path"), Some("/messages"))
  assert_eq(captured.get("x_api_key"), Some("sk-ant"))
  assert_eq(captured.get("anthropic_version"), Some("2023-06-01"))
  assert_eq(captured.get("auth"), Some(""))
  let body = captured.get("body").unwrap_or("")
  assert_true(body.contains("\"max_tokens\":4096"))
  assert_true(body.contains("\"system\":\"你是助手\""))
}

///|
async test "chat_once：google 走 :generateContent 路径 + x-goog-api-key" {
  let server = @socket.TcpServer(@socket.Addr::new(0x7F000001, 0))
  let port = server.addr.port()
  let captured : Map[String, String] = Map([])
  let reply =
    #|{"candidates":[{"content":{"parts":[{"text":"你好"}],"role":"model"},"finishReason":"STOP"}],"usageMetadata":{"promptTokenCount":4,"candidatesTokenCount":2}}
  @async.with_task_group(group => {
    group.spawn_bg(no_wait=true, () => {
      fake_protocol_upstream(server, captured, 200, reply)
    })
    @async.sleep(60)
    let request = @llm-gateway.ChatRequest::new("default").with_messages([
      chat_msg("user", "你好"),
    ])
    let result = @llm-gateway.chat_once(
      "http://127.0.0.1:\{port}",
      "goog-key",
      request,
      "gemini-2.0-flash",
      protocol="google",
    ) catch {
      error => fail(@llm-gateway.LlmError::message(error))
    }
    assert_eq(result.content, "你好")
    assert_eq(result.input_tokens, 4)
  })
  // base 没带版本段 → 自动补 /v1beta；模型名在路径里
  assert_eq(
    captured.get("path"),
    Some("/v1beta/models/gemini-2.0-flash:generateContent"),
  )
  assert_eq(captured.get("x_goog_api_key"), Some("goog-key"))
  assert_eq(captured.get("auth"), Some(""))
  let body = captured.get("body").unwrap_or("")
  assert_true(body.contains("\"contents\""))
}

///|
async test "chat_stream：anthropic SSE 归一成 OpenAI 分片" {
  let server = @socket.TcpServer(@socket.Addr::new(0x7F000001, 0))
  let port = server.addr.port()
  let captured : Map[String, String] = Map([])
  let reply =
    #|event: content_block_delta
    #|data: {"type":"content_block_delta","delta":{"type":"text_delta","text":"你"}}
    #|
    #|event: content_block_delta
    #|data: {"type":"content_block_delta","delta":{"type":"text_delta","text":"好"}}
    #|
    #|event: message_delta
    #|data: {"type":"message_delta","delta":{"stop_reason":"end_turn"}}
    #|
    #|event: message_stop
    #|data: {"type":"message_stop"}
    #|
  @async.with_task_group(group => {
    group.spawn_bg(no_wait=true, () => {
      fake_protocol_upstream(server, captured, 200, reply)
    })
    @async.sleep(60)
    let request = @llm-gateway.ChatRequest::new("default").with_messages([
      chat_msg("user", "你好"),
    ])
    let payloads = @llm-gateway.chat_stream(
      "http://127.0.0.1:\{port}",
      "sk-ant",
      request,
      "claude-sonnet-4",
      protocol="anthropic",
    ) catch {
      error => fail(@llm-gateway.LlmError::message(error))
    }
    // 2 个文本增量 + 1 个结束分片；message_stop 被跳过
    assert_eq(payloads.length(), 3)
    let deltas : Array[@llm-gateway.StreamDelta] = []
    for payload in payloads {
      deltas.push(@llm-gateway.delta_of(@json.parse(payload)))
    }
    let (content, _tools, finish) = @llm-gateway.aggregate_deltas(deltas)
    assert_eq(content, "你好")
    assert_eq(finish, "stop")
  })
  let body = captured.get("body").unwrap_or("")
  assert_true(body.contains("\"stream\":true"))
}

///|
async test "chat_with_route：按 provider.protocol 选上游协议" {
  let server = @socket.TcpServer(@socket.Addr::new(0x7F000001, 0))
  let port = server.addr.port()
  let captured : Map[String, String] = Map([])
  let reply =
    #|{"content":[{"type":"text","text":"路由你好"}],"stop_reason":"end_turn"}
  let config_json = @json.parse(
    "{\"llm\":{\"providers\":[{\"name\":\"ant\",\"base_url\":\"http://127.0.0.1:\{port}\",\"key_ref\":\"ant_key\",\"models\":[\"claude-sonnet-4\"],\"protocol\":\"anthropic\"}],\"models\":{\"default\":[{\"provider\":\"ant\",\"model\":\"claude-sonnet-4\"}]}}}",
  ) catch {
    _ => fail("配置解析失败")
  }
  let config = @llm-gateway.parse_gateway_config(config_json) catch {
    _ => fail("网关配置解析失败")
  }
  @async.with_task_group(group => {
    group.spawn_bg(no_wait=true, () => {
      fake_protocol_upstream(server, captured, 200, reply)
    })
    @async.sleep(60)
    let request = @llm-gateway.ChatRequest::new("default").with_messages([
      chat_msg("user", "你好"),
    ])
    let result = @llm-gateway.chat_with_route(
      config,
      fn(_ref) { "sk-ant" },
      "default",
      request,
    ) catch {
      error => fail(@llm-gateway.LlmError::message(error))
    }
    assert_eq(result.content, "路由你好")
  })
  // 协议来自 provider 配置：走 /messages 而不是 /chat/completions
  assert_eq(captured.get("path"), Some("/messages"))
  assert_eq(captured.get("x_api_key"), Some("sk-ant"))
}
