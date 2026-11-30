///|
/// 起一个只应答一次的假 OpenAI server，返回端口。
async fn start_fake_openai(
  group : @async.TaskGroup[Unit],
  status : Int32,
  body : String,
) -> Int32 {
  let server = @socket.TcpServer(@socket.Addr::new(0x7F000001, 0))
  let port = server.addr.port()
  group.spawn_bg(() => {
    let (conn, _) = server.accept() catch { _ => return }
    let sc = @http.ServerConnection::new(conn)
    let _request = sc.read_request() catch { _ => return }
    sc.skip_request_body() catch {
      _ => ()
    }
    let headers : Map[@http.CaseInsensitiveString, String] = Map([])
    headers[@http.CaseInsensitiveString("content-type")] = "application/json"
    sc.send_response(status, "OK", extra_headers=headers) catch {
      _ => return
    }
    sc.write(@utf8.encode(body)) catch {
      _ => ()
    }
    sc.end_response() catch {
      _ => ()
    }
    sc.close()
    server.close()
  })
  port
}

///|
async test "非流式 chat 走真实 HTTP 路径" {
  @async.with_task_group(group => {
    let body =
      #|{"choices":[{"message":{"content":"你好"},"finish_reason":"stop"}],"usage":{"prompt_tokens":5,"completion_tokens":2}}
    let port = start_fake_openai(group, 200, body)
    @async.sleep(50)
    let request = @llm-gateway.ChatRequest::new("default")
    let result = @llm-gateway.chat_once(
      "http://127.0.0.1:\{port}/v1",
      "",
      request,
      "gpt-4o-mini",
    )
    assert_eq(result.content, "你好")
    assert_eq(result.finish_reason, "stop")
    assert_eq(result.input_tokens, 5)
    assert_eq(result.output_tokens, 2)
    assert_false(result.estimated_tokens)
  })
}

///|
async test "上游 401 映射为 Auth 错误" {
  @async.with_task_group(group => {
    let port = start_fake_openai(group, 401, "{\"error\":\"bad key\"}")
    @async.sleep(50)
    let request = @llm-gateway.ChatRequest::new("default")
    let code = try {
      let _ = @llm-gateway.chat_once(
        "http://127.0.0.1:\{port}/v1",
        "bad",
        request,
        "m",
      )
      "none"
    } catch {
      error => @llm-gateway.LlmError::error_code(error)
    }
    assert_eq(code, "AUTH")
  })
}

///|
async test "流式 chat 解析 SSE 分片" {
  @async.with_task_group(group => {
    let body =
      #|data: {"choices":[{"delta":{"content":"你"}}]}
      #|
      #|data: {"choices":[{"delta":{"content":"好"}}]}
      #|
      #|data: [DONE]
      #|
    let port = start_fake_openai(group, 200, body)
    @async.sleep(50)
    let request = @llm-gateway.ChatRequest::new("default")
    let payloads = @llm-gateway.chat_stream(
      "http://127.0.0.1:\{port}/v1",
      "",
      request,
      "m",
    )
    assert_eq(payloads.length(), 2)
    let deltas : Array[@llm-gateway.StreamDelta] = []
    for payload in payloads {
      deltas.push(@llm-gateway.delta_of(@json.parse(payload)))
    }
    let (content, _tools, _finish) = @llm-gateway.aggregate_deltas(deltas)
    assert_eq(content, "你好")
  })
}
