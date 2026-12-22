///|
/// 假 SSE 上游：发两个内容增量后关闭连接。
async fn fake_sse_upstream(server : @socket.TcpServer) -> Unit {
  let (conn, _) = server.accept() catch { _ => return }
  let sc = @http.ServerConnection::new(conn)
  let _ = sc.read_request() catch { _ => return }
  let _ = sc.read_all() catch { _ => @utf8.encode("") }
  let headers : Map[@http.CaseInsensitiveString, String] = Map([])
  headers[@http.CaseInsensitiveString("content-type")] = "text/event-stream"
  sc.send_response(200, "OK", extra_headers=headers) catch {
    _ => return
  }
  let body =
    #|data: {"choices":[{"delta":{"content":"你"}}]}
    #|data: {"choices":[{"delta":{"content":"好"}}]}
    #|data: [DONE]
    #|
  sc.write(@utf8.encode(body)) catch {
    _ => ()
  }
  sc.end_response() catch {
    _ => ()
  }
  sc.close()
  server.close()
}

///|
async test "chat_stream_cb：增量回调，边读边推（非整包回放）" {
  let server = @socket.TcpServer(@socket.Addr::new(0x7F000001, 0))
  let port = server.addr.port()
  let chunks : Array[String] = []
  @async.with_task_group(group => {
    group.spawn_bg(no_wait=true, () => fake_sse_upstream(server))
    @async.sleep(50)
    let request = @llm-gateway.ChatRequest::new("default").with_messages([
      Json::object({
        "role": Json::string("user"),
        "content": Json::string("hi"),
      }),
    ])
    ignore(
      @llm-gateway.chat_stream_cb(
        "http://127.0.0.1:\{port}/v1",
        "",
        request,
        "m",
        fn(text) { chunks.push(text) },
      ) catch {
        error => fail(@llm-gateway.LlmError::message(error))
      },
    )
  })
  assert_eq(chunks.length(), 2)
  assert_eq(chunks[0], "你")
  assert_eq(chunks[1], "好")
}

///|
test "delta_of：提取 reasoning_content / reasoning / reasoning_text" {
  let mk = fn(field : String) -> Json {
    let delta : Map[String, Json] = Map([])
    delta[field] = Json::string("思")
    Json::object({
      "choices": Json::array([Json::object({ "delta": Json::object(delta) })]),
    })
  }
  assert_eq(@llm-gateway.delta_of(mk("reasoning_content")).reasoning, "思")
  assert_eq(@llm-gateway.delta_of(mk("reasoning")).reasoning, "思")
  assert_eq(@llm-gateway.delta_of(mk("reasoning_text")).reasoning, "思")
  assert_eq(@llm-gateway.delta_of(mk("content")).reasoning, "")
}

///|
/// 假上游：先吐思维链再吐内容。
async fn fake_think_upstream(server : @socket.TcpServer) -> Unit {
  let (conn, _) = server.accept() catch { _ => return }
  let sc = @http.ServerConnection::new(conn)
  let _ = sc.read_request() catch { _ => return }
  let _ = sc.read_all() catch { _ => @utf8.encode("") }
  let headers : Map[@http.CaseInsensitiveString, String] = Map([])
  headers[@http.CaseInsensitiveString("content-type")] = "text/event-stream"
  sc.send_response(200, "OK", extra_headers=headers) catch {
    _ => return
  }
  let body =
    #|data: {"choices":[{"delta":{"reasoning_content":"想"}}]}
    #|data: {"choices":[{"delta":{"content":"答"}}]}
    #|data: [DONE]
    #|
  sc.write(@utf8.encode(body)) catch {
    _ => ()
  }
  sc.end_response() catch {
    _ => ()
  }
  sc.close()
  server.close()
}

///|
async test "chat_stream_cb：思维链与内容分流回调" {
  let server = @socket.TcpServer(@socket.Addr::new(0x7F000001, 0))
  let port = server.addr.port()
  let thinks : Array[String] = []
  let contents : Array[String] = []
  @async.with_task_group(group => {
    group.spawn_bg(no_wait=true, () => fake_think_upstream(server))
    @async.sleep(50)
    let request = @llm-gateway.ChatRequest::new("default")
    ignore(
      @llm-gateway.chat_stream_cb(
        "http://127.0.0.1:\{port}/v1",
        "",
        request,
        "m",
        fn(text) { contents.push(text) },
        on_think=fn(text) { thinks.push(text) },
      ) catch {
        error => fail(@llm-gateway.LlmError::message(error))
      },
    )
  })
  assert_eq(thinks.length(), 1)
  assert_eq(thinks[0], "想")
  assert_eq(contents.length(), 1)
  assert_eq(contents[0], "答")
}
