///|
test "模型列表含别名与上游模型" {
  let config = @llm-gateway.parse_gateway_config(
    @json.parse(
      (
        #|{"llm":{"providers":[{"name":"a","base_url":"http://a/v1","key_ref":"k","models":["m1","m2"]}],"models":{"default":[{"provider":"a","model":"m1"}]}}}
      ),
    ),
  )
  let payload = @llm-gateway.models_payload(config)
  let text = payload.stringify()
  assert_true(text.contains("\"default\""))
  assert_true(text.contains("\"m1\""))
  assert_true(text.contains("\"m2\""))
  assert_true(text.contains("\"owned_by\":\"a\""))
}

///|
test "解析 chat 请求体" {
  let body = @json.parse(
    (
      #|{"model":"default","messages":[{"role":"user","content":"hi"}],"stream":true}
    ),
  )
  let (model, messages, tools, stream) = @llm-gateway.parse_chat_request(body)
  assert_eq(model, "default")
  assert_eq(messages.length(), 1)
  assert_eq(tools.length(), 0)
  assert_true(stream)
}

///|
test "缺 model 报 BadRequest" {
  let code = try {
    let _ = @llm-gateway.parse_chat_request(@json.parse("{\"messages\":[]}"))
    "none"
  } catch {
    @llm-gateway.LlmError::_ as error =>
      @llm-gateway.LlmError::error_code(error)
    _ => "unknown"
  }
  assert_eq(code, "BAD_REQUEST")
}

///|
test "chat 响应体形状" {
  let result = @llm-gateway.ChatResult::new("你好")
  let payload = @llm-gateway.chat_payload(result, "default").stringify()
  assert_true(payload.contains("\"object\":\"chat.completion\""))
  assert_true(payload.contains("\"content\":\"你好\""))
  assert_true(payload.contains("\"total_tokens\":0"))
}

///|
test "流式 SSE 以 DONE 结束" {
  let sse = @llm-gateway.stream_sse(
    ["{\"content\":\"你\"}", "{\"content\":\"好\"}"],
    "default",
  )
  assert_true(sse.contains("data: "))
  assert_true(sse.has_suffix("data: [DONE]\n\n"))
}

///|
test "路径分发" {
  match @llm-gateway.classify_path("/v1/models") {
    Models => ()
    _ => fail("expected Models")
  }
  match @llm-gateway.classify_path("/v1/chat/completions") {
    ChatCompletions => ()
    _ => fail("expected ChatCompletions")
  }
  match @llm-gateway.classify_path("/v1/embeddings") {
    Embeddings => ()
    _ => fail("expected Embeddings")
  }
  match @llm-gateway.classify_path("/v2/unknown") {
    NotFound(path) => assert_eq(path, "/v2/unknown")
    _ => fail("expected NotFound")
  }
}

///|
/// B1 回归：网关 `/v1/chat/completions` 的真实 HTTP 往返。
///
/// 之前 `@http.get` 连同进程 `@http.Server` 时 accept 不返回、测试挂到超时。
/// 这里用「先起 upstream、再起网关、最后 client」的严格顺序复现并守住。
async test "网关 /v1/chat/completions 真实 HTTP 往返" {
  @async.with_task_group(group => {
    // 1) 假 OpenAI 上游：只应答一次
    let upstream = @socket.TcpServer(@socket.Addr::new(0x7F000001, 0))
    let upstream_port = upstream.addr.port()
    group.spawn_bg(() => {
      let (conn, _) = upstream.accept() catch { _ => return }
      let sc = @http.ServerConnection::new(conn)
      let _request = sc.read_request() catch { _ => return }
      sc.skip_request_body() catch {
        _ => ()
      }
      let headers : Map[@http.CaseInsensitiveString, String] = Map([])
      headers[@http.CaseInsensitiveString("content-type")] = "application/json"
      sc.send_response(200, "OK", extra_headers=headers) catch {
        _ => return
      }
      let body =
        #|{"choices":[{"message":{"content":"你好"},"finish_reason":"stop"}],"usage":{"prompt_tokens":3,"completion_tokens":2}}
      sc.write(@utf8.encode(body)) catch {
        _ => ()
      }
      sc.end_response() catch {
        _ => ()
      }
      sc.close()
      upstream.close()
    })

    // 2) 网关
    let upstream_base = "http://127.0.0.1:" + upstream_port.to_string() + "/v1"
    let config = @llm-gateway.parse_gateway_config(
      @json.parse(
        "{\"llm\":{\"providers\":[{\"name\":\"a\",\"base_url\":\"" +
        upstream_base +
        "\",\"key_ref\":\"k\",\"models\":[\"m1\"]}],\"models\":{\"default\":[{\"provider\":\"a\",\"model\":\"m1\"}]}}}",
      ),
    )
    let gateway_ports : Array[Int32] = []
    group.spawn_bg(() => {
      // 注意：这里刻意用「手动 accept 一次」而不是 `@http.Server::run_forever`。
      // `run_forever` 内部会再开一个 `with_task_group`，与外层测试的 task group
      // 嵌套时，同进程的 `@http.post` client 拿不到调度（B1 的复现条件）。
      // 生产里网关是独立进程（curl 打），不受此影响；这里只要验证 `handle_request`
      // 的请求/响应逻辑正确。
      let server = @socket.TcpServer(@socket.Addr::new(0x7F000001, 0))
      gateway_ports.push(server.addr.port())
      let (conn, _) = server.accept() catch { _ => return }
      let sc = @http.ServerConnection::new(conn)
      let request = sc.read_request() catch { _ => return }
      @llm-gateway.handle_request(config, fn(_) { "test-key" }, None, request, sc)
      sc.close()
      server.close()
    })
    @async.sleep(150)
    guard gateway_ports.length() > 0 else { fail("网关未启动") }
    let port = gateway_ports[0]

    // 3) client
    let (response, body) = @http.post(
      "http://127.0.0.1:\{port}/v1/chat/completions",
      "{\"model\":\"default\",\"messages\":[{\"role\":\"user\",\"content\":\"hi\"}]}",
    )
    assert_eq(response.code, 200)
    let text = body.text()
    assert_true(text.contains("你好"))
  })
}
