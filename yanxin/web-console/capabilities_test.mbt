///|
/// 建一个带 agents/sessions/messages 表 + 可写数据目录 + 已登录会话的 app。
async fn cap_app(tag : String) -> (@web-console.ConsoleApp, String, String) {
  let db = @storage.Db::open("/tmp/yanxin-cap-\{tag}-\{@env.now()}.db") catch {
    _ => fail("打开数据库失败")
  }
  @storage.migrate(db, [
    @web-console.console_migration(),
    @agent-engine.agent_engine_migration(),
  ]) catch {
    _ => fail("迁移失败")
  }
  let dir = @fs.tmpdir(prefix="yanxin-cap-dir-\{tag}-") catch {
    _ => fail("建临时目录失败")
  }
  let app = @web-console.ConsoleApp::new(db, data_dir=dir)
  app.auth.set_admin("admin", "pw") catch {
    _ => fail("设置管理员失败")
  }
  let token = app.auth.create_session("admin") catch {
    _ => fail("创建会话失败")
  }
  (app, "yanxin_session=" + token, token)
}

///|
async test "mcp 面板：保存 / 列表 / 删除，配置真的落 config.yml" {
  let (app, cookie, csrf) = cap_app("mcp")
  let saved = @web-console.handle_api(
    app,
    "POST",
    "/api/mcp",
    Json::object({
      "name": Json::string("fs"),
      "transport": Json::string("stdio"),
      "command": Json::string("npx"),
      "args": Json::string("-y @modelcontextprotocol/server-filesystem"),
      "risk": Json::string("read"),
    }),
    cookie~,
    csrf~,
  ) catch {
    _ => fail("调用失败")
  }
  assert_eq(saved.status, 200)
  let listed = @web-console.handle_api(
    app,
    "GET",
    "/api/mcp",
    Json::null(),
    cookie~,
  ) catch {
    _ => fail("调用失败")
  }
  let body = listed.body.stringify()
  assert_true(body.contains("fs"))
  assert_true(body.contains("stdio"))
  // http 也要能存，但缺 url 必须拒
  let bad = @web-console.handle_api(
    app,
    "POST",
    "/api/mcp",
    Json::object({
      "name": Json::string("h"),
      "transport": Json::string("http"),
    }),
    cookie~,
    csrf~,
  ) catch {
    _ => fail("调用失败")
  }
  assert_eq(bad.status, 400)
  let deleted = @web-console.handle_api(
    app,
    "POST",
    "/api/mcp/delete",
    Json::object({ "name": Json::string("fs") }),
    cookie~,
    csrf~,
  ) catch {
    _ => fail("调用失败")
  }
  assert_eq(deleted.status, 200)
  let after = @web-console.handle_api(
    app,
    "GET",
    "/api/mcp",
    Json::null(),
    cookie~,
  ) catch {
    _ => fail("调用失败")
  }
  assert_false(after.body.stringify().contains("\"fs\""))
  @fs.rmdir(app.data_dir, recursive=true) catch {
    _ => ()
  }
}

///|
async test "a2a 面板：保存 / 列表 / token 生成" {
  let (app, cookie, csrf) = cap_app("a2a")
  let saved = @web-console.handle_api(
    app,
    "POST",
    "/api/a2a",
    Json::object({
      "name": Json::string("peer"),
      "base_url": Json::string("https://peer.example.com"),
    }),
    cookie~,
    csrf~,
  ) catch {
    _ => fail("调用失败")
  }
  assert_eq(saved.status, 200)
  let listed = @web-console.handle_api(
    app,
    "GET",
    "/api/a2a",
    Json::null(),
    cookie~,
  ) catch {
    _ => fail("调用失败")
  }
  assert_true(listed.body.stringify().contains("peer.example.com"))
  // 非 http(s) 的 base_url 拒绝
  let bad = @web-console.handle_api(
    app,
    "POST",
    "/api/a2a",
    Json::object({
      "name": Json::string("x"),
      "base_url": Json::string("ftp://x"),
    }),
    cookie~,
    csrf~,
  ) catch {
    _ => fail("调用失败")
  }
  assert_eq(bad.status, 400)
  // token：首次生成、二次稳定
  let first = @web-console.handle_api(
    app,
    "GET",
    "/api/a2a/token",
    Json::null(),
    cookie~,
  ) catch {
    _ => fail("调用失败")
  }
  assert_eq(first.status, 200)
  let token1 = @web-console.ensure_a2a_token(app.data_dir) catch { _ => "" }
  assert_true(token1.length() >= 16)
  let again = @web-console.read_a2a_token(app.data_dir) catch { _ => "" }
  assert_eq(token1, again)
  @fs.rmdir(app.data_dir, recursive=true) catch {
    _ => ()
  }
}

///|
/// 假上游：一次流式回复（供 A2A 服务端测试用）。
async fn fake_model_upstream(server : @socket.TcpServer) -> Unit {
  // 多次 accept：同一测试里可能连发多条消息（新对话 / 续聊 / 指定模型）。
  for _i = 0; _i < 12; _i = _i + 1 {
    let (conn, _) = server.accept() catch { _ => return }
    let sc = @http.ServerConnection::new(conn)
    let _ = sc.read_request() catch {
      _ => {
        sc.close()
        continue
      }
    }
    let _ = sc.read_all() catch { _ => @utf8.encode("") }
    let headers : Map[@http.CaseInsensitiveString, String] = Map([])
    headers[@http.CaseInsensitiveString("content-type")] = "text/event-stream"
    sc.send_response(200, "OK", extra_headers=headers) catch {
      _ => {
        sc.close()
        continue
      }
    }
    let body =
      #|data: {"choices":[{"delta":{"content":"我是小研"}}]}
      #|data: {"choices":[{"delta":{"content":"呀"}}]}
      #|data: [DONE]
      #|
    sc.write(@utf8.encode(body)) catch {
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
async test "a2a 服务端：agent card 形状 + message/send 跑通 Agent" {
  let (app, _cookie, _csrf) = cap_app("server")
  // Agent + 网关配置（指向假上游）
  let agent = @agent-engine.Agent::create(
    app.db,
    app.data_dir,
    "yanzhi",
    "研心",
  ) catch {
    _ => fail("创建 Agent 失败")
  }
  assert_eq(agent.id(), "yanzhi")
  let upstream = @socket.TcpServer(@socket.Addr::new(0x7F000001, 0))
  let port = upstream.addr.port()
  @async.with_task_group(group => {
    group.spawn_bg(no_wait=true, () => fake_model_upstream(upstream))
    @async.sleep(50)
    ignore(
      @web-console.save_provider(
        app.data_dir,
        "default",
        "http://127.0.0.1:\{port}/v1",
        "",
        "m1",
        api_key="k",
      ),
    )
    // 等配置落盘
    @async.sleep(30)
    // agent card
    let card = @web-console.local_agent_card(app, "https://host.example.com")
    let parsed = @a2a.parse_agent_card(card) catch {
      _ => fail("Agent Card 不合法")
    }
    assert_eq(parsed.url, "https://host.example.com")
    assert_eq(parsed.skills.length(), 1)
    // message/send
    let request = @json.parse(
      "{\"jsonrpc\":\"2.0\",\"id\":7,\"method\":\"message/send\",\"params\":{\"message\":{\"role\":\"user\",\"parts\":[{\"kind\":\"text\",\"text\":\"你好\"}]}}}",
    ) catch {
      _ => fail("fixture 解析失败")
    }
    let response = @web-console.handle_a2a_rpc(
      app,
      request.stringify(),
      "https://host.example.com",
    ) catch {
      _ => fail("A2A 调用失败")
    }
    let text = response.stringify()
    assert_true(text.contains("\"result\""))
    assert_true(text.contains("我是小研"))
    // 未知方法要回 JSON-RPC 错误
    let unknown = @web-console.handle_a2a_rpc(
      app, "{\"jsonrpc\":\"2.0\",\"id\":1,\"method\":\"tasks/get\",\"params\":{}}",
      "https://host.example.com",
    ) catch {
      _ => fail("A2A 调用失败")
    }
    assert_true(unknown.stringify().contains("-32601"))
  })
  @fs.rmdir(app.data_dir, recursive=true) catch {
    _ => ()
  }
}

///|
async test "capabilities：配置了 A2A Agent 就会注册成工具" {
  let (app, _cookie, _csrf) = cap_app("tools")
  ignore(
    @web-console.save_a2a_agent(
      app.data_dir,
      "peer",
      "https://peer.example.com",
      true,
    ),
  )
  let names_ref : Ref[Array[String]] = Ref([])
  @async.with_task_group(group => {
    let bundle = @web-console.build_agent_tools(app, group)
    let out : Array[String] = []
    for name, _tool in bundle.tools {
      out.push(name)
    }
    names_ref.val = out
  })
  // 工具表已按 X5 扩到「文件 / shell / HTTP / PTY 终端 / 定时」五组，
  // A2A 再叠一个；这个用例只验证 A2A 与内置工具同表共存，不锁死总数细节，
  // 但要把每一组的代表工具都断言到，避免新组静默消失。
  let has = fn(name : String) { names_ref.val.contains(name) }
  assert_true(has("a2a.peer.send"))
  assert_true(has("read_file"))
  assert_true(has("write_file"))
  assert_true(has("list_dir"))
  assert_true(has("search"))
  assert_true(has("shell"))
  assert_true(has("http_get"))
  // X5：PTY 终端与定时工具必须真的进了对话工具表
  assert_true(has("terminal_spawn"))
  assert_true(has("terminal_kill"))
  assert_true(has("schedule_add"))
  assert_eq(names_ref.val.length(), 12)
  @fs.rmdir(app.data_dir, recursive=true) catch {
    _ => ()
  }
}

///|
async test "chat：新对话建独立会话，指定模型走 provider 直连" {
  let (app, cookie, _csrf) = cap_app("chatsess")
  let upstream = @socket.TcpServer(@socket.Addr::new(0x7F000001, 0))
  let port = upstream.addr.port()
  @async.with_task_group(group => {
    group.spawn_bg(no_wait=true, () => fake_model_upstream(upstream))
    @async.sleep(50)
    ignore(
      @web-console.save_provider(
        app.data_dir,
        "p1",
        "http://127.0.0.1:\{port}/v1",
        "",
        "m1",
        api_key="k",
      ),
    )
    @async.sleep(30)
    ignore(
      @agent-engine.Agent::create(app.db, app.data_dir, "yanzhi", "研心"),
    )
    // 两次「新对话」→ 两个不同 session_id
    let first = @web-console.stream_message(
      app.db,
      app.data_dir,
      "yanzhi",
      "web",
      "hi",
      fn(_c) {  },
      fn(_t) {  },
      new_session=true,
    ) catch {
      _ => fail("第一次发送失败")
    }
    let second = @web-console.stream_message(
      app.db,
      app.data_dir,
      "yanzhi",
      "web",
      "hi again",
      fn(_c) {  },
      fn(_t) {  },
      new_session=true,
    ) catch {
      _ => fail("第二次发送失败")
    }
    assert_true(first.session_id != second.session_id)
    // 带 session_id 续聊：沿用同一会话
    let third = @web-console.stream_message(
      app.db,
      app.data_dir,
      "yanzhi",
      "web",
      "continue",
      fn(_c) {  },
      fn(_t) {  },
      session_id=second.session_id,
    ) catch {
      _ => fail("续聊失败")
    }
    assert_eq(third.session_id, second.session_id)
    // 指定 provider + model 直连
    let via_model = @web-console.stream_message(
      app.db,
      app.data_dir,
      "yanzhi",
      "web",
      "hi",
      fn(_c) {  },
      fn(_t) {  },
      new_session=true,
      provider="p1",
      model="m1",
    ) catch {
      _ => fail("指定模型发送失败")
    }
    assert_true(via_model.content != "")
  })
  // /api/models 列出上游模型
  let listed = @web-console.handle_api(
    app,
    "GET",
    "/api/models",
    Json::null(),
    cookie~,
  ) catch {
    _ => fail("调用失败")
  }
  assert_eq(listed.status, 200)
  let body = listed.body.stringify()
  assert_true(body.contains("m1"))
  assert_true(body.contains("p1"))
  @fs.rmdir(app.data_dir, recursive=true) catch {
    _ => ()
  }
}

///|
/// 假上游：按脚本依次返回 SSE 消息体（每条连接一个，供多轮工具调用用）。
async fn fake_scripted_upstream(
  server : @socket.TcpServer,
  bodies : Array[String],
) -> Unit {
  for body in bodies {
    let (conn, _) = server.accept() catch { _ => return }
    let sc = @http.ServerConnection::new(conn)
    let _ = sc.read_request() catch {
      _ => {
        sc.close()
        continue
      }
    }
    let _ = sc.read_all() catch { _ => @utf8.encode("") }
    let headers : Map[@http.CaseInsensitiveString, String] = Map([])
    headers[@http.CaseInsensitiveString("content-type")] = "text/event-stream"
    sc.send_response(200, "OK", extra_headers=headers) catch {
      _ => {
        sc.close()
        continue
      }
    }
    sc.write(@utf8.encode(body)) catch {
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
/// 一次「模型要调工具 → 拿结果 → 收尾」的两轮 SSE 脚本。
fn tool_then_text_body(
  tool_name : String,
  arguments : String,
  final_text : String,
) -> Array[String] {
  [
    "data: {\"choices\":[{\"delta\":{\"tool_calls\":[{\"index\":0,\"id\":\"c1\",\"function\":{\"name\":\"" +
    tool_name +
    "\",\"arguments\":\"" +
    arguments +
    "\"}}]}}]}\n\ndata: {\"choices\":[{\"delta\":{},\"finish_reason\":\"tool_calls\"}]}\n\ndata: [DONE]\n\n",
    "data: {\"choices\":[{\"delta\":{\"content\":\"" +
    final_text +
    "\"}}]}\n\ndata: [DONE]\n\n",
  ]
}

///|
async test "内置工具：模型要写文件，就真的写进工作区" {
  let (app, _cookie, _csrf) = cap_app("builtin")
  ignore(@agent-engine.Agent::create(app.db, app.data_dir, "yanzhi", "研心"))
  let upstream = @socket.TcpServer(@socket.Addr::new(0x7F000001, 0))
  let port = upstream.addr.port()
  let bodies = tool_then_text_body(
    "write_file", "{\\\"path\\\":\\\"hello.txt\\\",\\\"content\\\":\\\"hi from tool\\\"}",
    "写好了",
  )
  @async.with_task_group(group => {
    group.spawn_bg(no_wait=true, () => fake_scripted_upstream(upstream, bodies))
    @async.sleep(50)
    ignore(
      @web-console.save_provider(
        app.data_dir,
        "p1",
        "http://127.0.0.1:\{port}/v1",
        "",
        "m1",
        api_key="k",
      ),
    )
    @async.sleep(30)
    let bundle = @web-console.build_agent_tools(app, group)
    for
      name in [
        "read_file", "write_file", "list_dir", "search", "shell", "http_get",
      ] {
      assert_true(bundle.tools.get(name) is Some(_))
    }
    match bundle.tools.get("shell") {
      Some(tool) => assert_true(tool.risk() is @agent-engine.Dangerous)
      None => fail("缺少 shell 工具")
    }
    let outcome = @web-console.stream_message(
      app.db,
      app.data_dir,
      "yanzhi",
      "web",
      "写到 hello.txt",
      fn(_c) {  },
      fn(_t) {  },
      tools=bundle.tools,
      new_session=true,
      provider="p1",
      model="m1",
    ) catch {
      _ => fail("对话失败")
    }
    assert_true(outcome.content.contains("写好了"))
    assert_true(outcome.tool_calls >= 1)
    let written = @fs.read_file(
      @web-console.agent_workspace(app.data_dir) + "/hello.txt",
    ) catch {
      _ => fail("工具没有真的写文件")
    }
    assert_eq(written.text(), "hi from tool")
  })
  @fs.rmdir(app.data_dir, recursive=true) catch {
    _ => ()
  }
}

///|
async test "内置工具：shell 默认被审批门拦下，勾选「允许危险工具」后才执行" {
  let (app, _cookie, _csrf) = cap_app("trust")
  ignore(@agent-engine.Agent::create(app.db, app.data_dir, "yanzhi", "研心"))
  let upstream = @socket.TcpServer(@socket.Addr::new(0x7F000001, 0))
  let port = upstream.addr.port()
  // 两轮对话：不授信 → 授信，每轮都是「先要工具、再收尾」两次请求
  let bodies = tool_then_text_body(
    "shell", "{\\\"cmd\\\":\\\"echo done > ran.txt\\\"}", "第一轮结束",
  )
  let more = tool_then_text_body(
    "shell", "{\\\"cmd\\\":\\\"echo done > ran.txt\\\"}", "第二轮结束",
  )
  @async.with_task_group(group => {
    group.spawn_bg(no_wait=true, () => {
      fake_scripted_upstream(upstream, bodies + more)
    })
    @async.sleep(50)
    ignore(
      @web-console.save_provider(
        app.data_dir,
        "p1",
        "http://127.0.0.1:\{port}/v1",
        "",
        "m1",
        api_key="k",
      ),
    )
    @async.sleep(30)
    let bundle = @web-console.build_agent_tools(app, group)
    // 第一轮：不授信 → 审批门拦下，命令没执行
    ignore(
      @web-console.stream_message(
        app.db,
        app.data_dir,
        "yanzhi",
        "web",
        "跑个命令",
        fn(_c) {  },
        fn(_t) {  },
        tools=bundle.tools,
        new_session=true,
        provider="p1",
        model="m1",
      ) catch {
        _ => fail("第一轮对话失败")
      },
    )
    let ws = @web-console.agent_workspace(app.data_dir)
    let first = @fs.readdir(ws) catch { _ => [] }
    assert_false(first.contains("ran.txt"))
    // 第二轮：显式授信 → 真的执行
    let second = @web-console.stream_message(
      app.db,
      app.data_dir,
      "yanzhi",
      "web",
      "再跑一次",
      fn(_c) {  },
      fn(_t) {  },
      tools=bundle.tools,
      new_session=true,
      provider="p1",
      model="m1",
      trust_tools=true,
    ) catch {
      _ => fail("第二轮对话失败")
    }
    assert_true(second.content.contains("第二轮结束"))
    let after = @fs.readdir(ws) catch { _ => [] }
    assert_true(after.contains("ran.txt"))
  })
  @fs.rmdir(app.data_dir, recursive=true) catch {
    _ => ()
  }
}

///|
async test "工具：统一入口走 tool-runtime（截断），并注册 terminal / memory / schedule" {
  let (app, _cookie, _csrf) = cap_app("unified")
  @storage.migrate(app.db, [
    @memory.memory_migration(),
    @scheduler.scheduler_migration(),
    @scheduler.scheduler_runs_migration(),
  ]) catch {
    _ => fail("迁移失败")
  }
  ignore(@agent-engine.Agent::create(app.db, app.data_dir, "yanzhi", "研心"))
  let warnings : Array[String] = []
  let tools = @web-console.build_builtin_tools(
    app,
    warnings,
    agent_id="yanzhi",
  ) catch {
    _ => fail("构建工具失败")
  }
  for name in [
    "read_file", "write_file", "list_dir", "search", "shell", "http_get",
    "terminal_spawn", "terminal_write", "terminal_read", "terminal_kill",
    "memory_recall", "memory_write", "schedule_add",
  ] {
    assert_true(tools.get(name) is Some(_))
  }
  // 统一入口：读 40k 字符的文件，tool-runtime.execute 会折成
  // {truncated:true,...}；旧的直接 tool.call 不会截断。
  let builder = StringBuilder()
  for _i = 0; _i < 40_000; _i = _i + 1 {
    builder.write_char('a')
  }
  let big_path = @web-console.agent_workspace(app.data_dir) + "/big.txt"
  @fs.write_file(big_path, @utf8.encode(builder.to_string())) catch {
    _ => fail("写大文件失败")
  }
  let reader = match tools.get("read_file") {
    Some(value) => value
    None => fail("缺少 read_file")
  }
  let result = (reader.handler)(
    Json::object({ "path": Json::string("big.txt") }),
  ) catch {
    _ => fail("调用 read_file 失败")
  }
  assert_true(result.stringify().contains("truncated"))
  @fs.rmdir(app.data_dir, recursive=true) catch {
    _ => ()
  }
}

///|
/// 假 A2A 对端：校验 `x-a2a-token`，通过则回一个文本 part。
async fn a2a_tool_test_server(
  server : @socket.TcpServer,
  expect_token : String,
  saw_token : Ref[Bool],
) -> Unit {
  let (conn, _) = server.accept() catch { _ => return }
  let sc = @http.ServerConnection::new(conn)
  let request = sc.read_request() catch {
    _ => {
      sc.close()
      return
    }
  }
  let _ = sc.read_all() catch { _ => @utf8.encode("") }
  let provided = match
    request.headers.get(@http.CaseInsensitiveString("x-a2a-token")) {
    Some(value) => value
    None => ""
  }
  let ok = provided == expect_token
  saw_token.val = ok
  let headers : @http.Headers = Map([])
  headers[@http.CaseInsensitiveString("content-type")] = "application/json"
  if !ok {
    sc.send_response(401, "Unauthorized", extra_headers=headers) catch {
      _ => ()
    }
    sc.write(@utf8.encode("{\"error\":\"missing token\"}")) catch { _ => () }
    sc.end_response() catch { _ => () }
    sc.close()
    return
  }
  let body = "{\"jsonrpc\":\"2.0\",\"id\":1,\"result\":{\"role\":\"agent\",\"parts\":[{\"kind\":\"text\",\"text\":\"来自远端的问候\"}]}}"
  sc.send_response(200, "OK", extra_headers=headers) catch { _ => () }
  sc.write(@utf8.encode(body)) catch { _ => () }
  sc.end_response() catch { _ => () }
  sc.close()
}

///|
async test "A2A 工具：带 token 调用，结果标来源 / untrusted，改配置不丢 token" {
  let (app, _cookie, _csrf) = cap_app("a2a-tool")
  let server = @socket.TcpServer(@socket.Addr::new(0x7F000001, 0))
  let port = server.addr.port()
  let ok_ref : Ref[Bool] = Ref(false)
  // 先配 token，再用不带 token 的保存覆盖一次：token 必须沿用旧值。
  ignore(
    @web-console.save_a2a_agent(
      app.data_dir,
      "peer",
      "http://127.0.0.1:\{port}",
      true,
      token="shared-secret",
    ),
  )
  ignore(
    @web-console.save_a2a_agent(
      app.data_dir,
      "peer",
      "http://127.0.0.1:\{port}",
      true,
    ),
  )
  @async.with_task_group(group => {
    group.spawn_bg(no_wait=true, () => {
      a2a_tool_test_server(server, "shared-secret", ok_ref)
    })
    @async.sleep(50)
    let bundle = @web-console.build_agent_tools(app, group)
    let tool = match bundle.tools.get("a2a.peer.send") {
      Some(value) => value
      None => fail("没有注册 a2a 工具")
    }
    let result = (tool.handler)(
      Json::object({ "message": Json::string("你好") }),
    ) catch {
      _ => fail("A2A 工具调用失败")
    }
    let text = result.stringify()
    assert_true(text.contains("\"untrusted\":true"))
    assert_true(text.contains("\"source\":\"a2a:peer\""))
    assert_true(text.contains("来自远端的问候"))
  })
  assert_true(ok_ref.val)
  @fs.rmdir(app.data_dir, recursive=true) catch {
    _ => ()
  }
}
