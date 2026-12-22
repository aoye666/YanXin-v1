///|
/// 建一个带 agents/sessions/messages/tasks 表的控制台。
async fn sse_event_app(tag : String) -> (@web-console.ConsoleApp, String) {
  let dir = @fs.tmpdir(prefix="yanxin-console-sse-\{tag}-") catch {
    _ => fail("建临时目录失败")
  }
  let db = @storage.Db::open(dir + "/test.db") catch {
    _ => fail("打开数据库失败")
  }
  @storage.migrate(db, [
    @web-console.console_migration(),
    @agent-engine.agent_engine_migration(),
  ]) catch {
    _ => fail("迁移失败")
  }
  (@web-console.ConsoleApp::new(db, data_dir=dir), dir)
}

///|
/// 一次流式回复的假上游。
async fn sse_chat_upstream(server : @socket.TcpServer) -> Unit {
  let (conn, _addr) = server.accept() catch { _ => return }
  let sc = @http.ServerConnection::new(conn)
  let _ = sc.read_request() catch {
    _ => {
      sc.close()
      return
    }
  }
  let _ = sc.read_all() catch { _ => @utf8.encode("") }
  let headers : @http.Headers = Map([])
  headers[@http.CaseInsensitiveString("content-type")] = "text/event-stream"
  sc.send_response(200, "OK", extra_headers=headers) catch {
    _ => {
      sc.close()
      return
    }
  }
  let body =
    #|data: {"choices":[{"delta":{"content":"我是小研"}}]}
    #|data: {"choices":[{"delta":{"content":"呀"}}]}
    #|data: [DONE]
    #|
  sc.write(@utf8.encode(body)) catch { _ => () }
  sc.end_response() catch { _ => () }
  sc.close()
}

///|
async test "SSE：任务创建 publish 到 tasks 与 tasks:<id>" {
  let (app, dir) = sse_event_app("task")
  ignore(@agent-engine.Agent::create(app.db, dir, "a1", "研心"))
  let hub = @web-console.sse_hub_for(dir)
  let sid = hub.subscribe("tasks")
  let queue : @aqueue.Queue[String] = @aqueue.Queue(kind=@aqueue.Kind::Unbounded)
  hub.attach("tasks", sid, queue)
  let outcome = @web-console.create_task(
    app,
    Json::object({
      "agent_id": Json::string("a1"),
      "title": Json::string("SSE 任务"),
    }),
  ) catch {
    _ => fail("创建任务失败")
  }
  match outcome {
    @web-console.ActionOk(_) => ()
    @web-console.ActionErr(message) => fail("创建任务失败：" + message)
  }
  let frame_value = queue.try_get() catch { _ => None }
  let frame = match frame_value {
    Some(value) => value
    None => ""
  }
  assert_true(frame.contains("event: task"))
  assert_true(frame.contains("\"state\":\"pending\""))
  assert_true(frame.contains("\"task_id\""))
  hub.detach("tasks", sid)
  hub.unsubscribe("tasks", sid)
  app.db.close()
  @fs.rmdir(dir, recursive=true) catch { _ => () }
}

///|
async test "SSE：对话 user / delta / done 事件进 chat 频道" {
  let (app, dir) = sse_event_app("chat")
  ignore(@agent-engine.Agent::create(app.db, dir, "a1", "研心"))
  let upstream = @socket.TcpServer(@socket.Addr::new(0x7F000001, 0))
  let port = upstream.addr.port()
  @async.with_task_group(group => {
    group.spawn_bg(no_wait=true, () => sse_chat_upstream(upstream))
    @async.sleep(50)
    ignore(
      @web-console.save_provider(
        dir,
        "default",
        "http://127.0.0.1:\{port}/v1",
        "",
        "m1",
        api_key="k",
      ),
    )
    @async.sleep(30)
    let hub = @web-console.sse_hub_for(dir)
    let sid = hub.subscribe("chat")
    let queue : @aqueue.Queue[String] = @aqueue.Queue(
      kind=@aqueue.Kind::Unbounded,
    )
    hub.attach("chat", sid, queue)
    let outcome = @web-console.stream_message(
      app.db,
      dir,
      "a1",
      "web",
      "你好",
      fn(_chunk) {  },
      fn(_think) {  },
      new_session=true,
    ) catch {
      _ => fail("流式对话失败")
    }
    assert_true(outcome.content.contains("我是小研"))
    let mut seen_user = false
    let mut seen_delta = false
    let mut seen_done = false
    for _i = 0; _i < 16; _i = _i + 1 {
      let frame_value = queue.try_get() catch { _ => None }
      let frame = match frame_value {
        Some(value) => value
        None => ""
      }
      if frame == "" {
        break
      }
      if frame.contains("event: user") {
        seen_user = true
      }
      if frame.contains("event: delta") {
        seen_delta = true
      }
      if frame.contains("event: done") {
        seen_done = true
      }
    }
    assert_true(seen_user)
    assert_true(seen_delta)
    assert_true(seen_done)
    hub.detach("chat", sid)
    hub.unsubscribe("chat", sid)
  })
  app.db.close()
  @fs.rmdir(dir, recursive=true) catch { _ => () }
}
