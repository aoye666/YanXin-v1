///|
/// 建一个迁移到最新（agent-engine + usage）的临时库，返回 `(db, path)`。
async fn engine_test_db(name : String) -> (@storage.Db, String) {
  let path = "/tmp/yanxin-engine-\{name}-\{@env.now().to_string()}.db"
  let _ = @fs.remove(path) catch { _ => () }
  let db = @storage.Db::open(path) catch { _ => fail("打开数据库失败") }
  @storage.migrate(db, [
    @agent-engine.agent_engine_migration(),
    @llm-gateway.usage_migration(),
  ]) catch {
    _ => fail("迁移失败")
  }
  (db, path)
}

///|
/// 假上游：按 `responses` 顺序应答，收到请求体记进 `bodies`。
async fn engine_fake_llm(
  port : @socket.TcpServer,
  responses : Array[String],
  bodies : Array[String],
) -> Unit {
  for response in responses {
    let (conn, _) = port.accept() catch { _ => return }
    let sc = @http.ServerConnection::new(conn)
    let _request = sc.read_request() catch { _ => return }
    let body = sc.read_all() catch { _ => @utf8.encode("") }
    bodies.push(body.text() catch { _ => "" })
    let headers : Map[@http.CaseInsensitiveString, String] = Map([])
    headers[@http.CaseInsensitiveString("content-type")] = "application/json"
    sc.send_response(200, "OK", extra_headers=headers) catch { _ => return }
    sc.write(@utf8.encode(response)) catch { _ => () }
    sc.end_response() catch { _ => () }
    sc.close()
  }
  port.close()
}

///|
/// 假上游（SSE）：把一个完整 SSE 响应体写回去。
async fn engine_fake_stream(
  port : @socket.TcpServer,
  body : String,
  bodies : Array[String],
) -> Unit {
  let (conn, _) = port.accept() catch { _ => return }
  let sc = @http.ServerConnection::new(conn)
  let _request = sc.read_request() catch { _ => return }
  let request_body = sc.read_all() catch { _ => @utf8.encode("") }
  bodies.push(request_body.text() catch { _ => "" })
  let headers : Map[@http.CaseInsensitiveString, String] = Map([])
  headers[@http.CaseInsensitiveString("content-type")] = "text/event-stream"
  sc.send_response(200, "OK", extra_headers=headers) catch { _ => return }
  sc.write(@utf8.encode(body)) catch { _ => () }
  sc.end_response() catch { _ => () }
  sc.close()
  port.close()
}

///|
fn engine_gateway(port : Int) -> @llm-gateway.GatewayConfig raise {
  let base = "http://127.0.0.1:" + port.to_string() + "/v1"
  @llm-gateway.parse_gateway_config(
    @json.parse(
      "{\"llm\":{\"providers\":[{\"name\":\"a\",\"base_url\":\"" +
      base +
      "\",\"key_ref\":\"k\",\"models\":[\"m1\"]}],\"models\":{\"default\":[{\"provider\":\"a\",\"model\":\"m1\"}]}}}",
    ),
  ) catch {
    _ => fail("解析网关配置失败")
  }
}

///|
/// 测试收尾：关库、删 db 与 agent 目录。
async fn engine_test_cleanup(
  db : @storage.Db,
  db_path : String,
  agent_dir : String,
) -> Unit {
  db.close()
  @fs.remove(db_path) catch { _ => () }
  @fs.rmdir(agent_dir, recursive=true) catch { _ => () }
}

///|
test "LoopConfig：tool_result_max_tokens 默认与覆盖" {
  let config = @agent-engine.LoopConfig::new("default")
  assert_eq(config.tool_result_max_tokens(), 4096)
  let custom = config.with_tool_result_max_tokens(256)
  assert_eq(custom.tool_result_max_tokens(), 256)
}

///|
test "LoopConfig：默认最大轮数为 120" {
  let config = @agent-engine.LoopConfig::new("default")
  assert_eq(config.max_turns, 120)
}

///|
async test "E1：run_once 注入的 memory 进入上游请求" {
  @async.with_task_group(group => {
    let port = @socket.TcpServer(@socket.Addr::new(0x7F000001, 0))
    let listen = port.addr.port()
    let bodies : Array[String] = []
    group.spawn_bg(() => {
      engine_fake_llm(
        port,
        [
          (
            #|{"choices":[{"message":{"content":"收到"},"finish_reason":"stop"}],"usage":{"prompt_tokens":5,"completion_tokens":2}}
          ),
        ],
        bodies,
      )
    })
    @async.sleep(100)
    let (db, db_path) = engine_test_db("mem-inject")
    let agent_dir = "/tmp/yanxin-engine-agent-mem"
    let agent = @agent-engine.Agent::create(
      db, agent_dir, "a1", "记忆",
    ) catch {
      _ => fail("创建 Agent 失败")
    }
    let session = @agent-engine.Session::open(
      db, "a1", "qq", "u1", "companion",
    ) catch {
      _ => fail("打开会话失败")
    }
    let memory = [
      @agent-engine.Message::new(@agent-engine.System, "MEMORY_ALPHA_42"),
    ]
    let reply = @agent-engine.run_once(
      db,
      engine_gateway(listen) catch { _ => fail("解析网关配置失败") },
      fn(_) { "test-key" },
      agent,
      session,
      @agent-engine.Mode::builtin(@agent-engine.Companion),
      @agent-engine.ApprovalGate::new(@agent-engine.Normal),
      Map([]),
      "你好",
      @agent-engine.LoopConfig::new("default"),
      memory~,
    ) catch {
      _ => fail("Agent 循环失败")
    }
    assert_eq(reply.content(), "收到")
    assert_eq(bodies.length(), 1)
    assert_true(bodies[0].contains("MEMORY_ALPHA_42"))
    engine_test_cleanup(db, db_path, agent_dir)
  })
}

///|
async test "E2：工具结果超过 tool_result_max_tokens 被截断" {
  @async.with_task_group(group => {
    let port = @socket.TcpServer(@socket.Addr::new(0x7F000001, 0))
    let listen = port.addr.port()
    let bodies : Array[String] = []
    group.spawn_bg(() => {
      engine_fake_llm(
        port,
        [
          (
            #|{"choices":[{"message":{"content":"","tool_calls":[{"id":"call_big","function":{"name":"big","arguments":"{}"}}]},"finish_reason":"tool_calls"}],"usage":{"prompt_tokens":5,"completion_tokens":2}}
          ),
          (
            #|{"choices":[{"message":{"content":"完成"},"finish_reason":"stop"}],"usage":{"prompt_tokens":9,"completion_tokens":2}}
          ),
        ],
        bodies,
      )
    })
    @async.sleep(100)
    let (db, db_path) = engine_test_db("truncate")
    let agent_dir = "/tmp/yanxin-engine-agent-trunc"
    let agent = @agent-engine.Agent::create(
      db, agent_dir, "a2", "截断",
    ) catch {
      _ => fail("创建 Agent 失败")
    }
    let session = @agent-engine.Session::open(
      db, "a2", "qq", "u1", "companion",
    ) catch {
      _ => fail("打开会话失败")
    }
    let handler : @agent-engine.ToolHandler = fn(_args) {
      Json::object({ "stdout": Json::string("x".repeat(2000)) })
    }
    let tools : Map[String, @agent-engine.RegisteredTool] = Map([
      (
        "big",
        @agent-engine.RegisteredTool::new(
          "big", "大输出", @agent-engine.Read, handler,
        ),
      ),
    ])
    let config = @agent-engine.LoopConfig::new("default")
      .with_tool_result_max_tokens(20)
    let reply = @agent-engine.run_once(
      db,
      engine_gateway(listen) catch { _ => fail("解析网关配置失败") },
      fn(_) { "test-key" },
      agent,
      session,
      @agent-engine.Mode::builtin(@agent-engine.Companion),
      @agent-engine.ApprovalGate::new(@agent-engine.Normal),
      tools,
      "跑个大工具",
      config,
    ) catch {
      _ => fail("Agent 循环失败")
    }
    assert_eq(reply.content(), "完成")
    assert_eq(reply.tool_calls(), 1)
    let messages = @agent-engine.Session::tail(db, session.id()) catch {
      _ => fail("读取消息失败")
    }
    let mut found = false
    for message in messages {
      if message.role is Tool {
        found = true
        assert_true(message.content.contains("truncated"))
        assert_true(message.content.contains("original_tokens"))
      }
    }
    assert_true(found)
    engine_test_cleanup(db, db_path, agent_dir)
  })
}

///|
async test "E4：Write 级工具调用写审计，Read 工具不写" {
  @async.with_task_group(group => {
    let port = @socket.TcpServer(@socket.Addr::new(0x7F000001, 0))
    let listen = port.addr.port()
    let bodies : Array[String] = []
    group.spawn_bg(() => {
      engine_fake_llm(
        port,
        [
          (
            #|{"choices":[{"message":{"content":"","tool_calls":[{"id":"call_sh","function":{"name":"shell","arguments":"{\"cmd\":\"ls\"}"}}]},"finish_reason":"tool_calls"}],"usage":{"prompt_tokens":5,"completion_tokens":2}}
          ),
          (
            #|{"choices":[{"message":{"content":"完成"},"finish_reason":"stop"}],"usage":{"prompt_tokens":9,"completion_tokens":2}}
          ),
        ],
        bodies,
      )
    })
    @async.sleep(100)
    let (db, db_path) = engine_test_db("audit")
    let agent_dir = "/tmp/yanxin-engine-agent-audit"
    let audit_path = "/tmp/yanxin-engine-audit-\{@env.now().to_string()}.jsonl"
    let _ = @fs.remove(audit_path) catch { _ => () }
    let agent = @agent-engine.Agent::create(
      db, agent_dir, "a3", "审计",
    ) catch {
      _ => fail("创建 Agent 失败")
    }
    let session = @agent-engine.Session::open(
      db, "a3", "qq", "u1", "companion",
    ) catch {
      _ => fail("打开会话失败")
    }
    let handler : @agent-engine.ToolHandler = fn(_args) {
      Json::object({ "ok": Json::boolean(true) })
    }
    let tools : Map[String, @agent-engine.RegisteredTool] = Map([
      (
        "shell",
        @agent-engine.RegisteredTool::new(
          "shell", "跑命令", @agent-engine.Write, handler,
        ),
      ),
    ])
    let log = @audit.AuditLog::new(audit_path)
    let reply = @agent-engine.run_once(
      db,
      engine_gateway(listen) catch { _ => fail("解析网关配置失败") },
      fn(_) { "test-key" },
      agent,
      session,
      @agent-engine.Mode::builtin(@agent-engine.Companion),
      @agent-engine.ApprovalGate::new(@agent-engine.Normal),
      tools,
      "跑命令",
      @agent-engine.LoopConfig::new("default"),
      audit=Some(log),
    ) catch {
      _ => fail("Agent 循环失败")
    }
    assert_eq(reply.content(), "完成")
    let text = @audit.AuditLog::read_all(log) catch { _ => fail("读取审计失败") }
    assert_true(text.contains("tool_call"))
    assert_true(text.contains("\"tool\":\"shell\""))
    assert_true(text.contains("\"risk\":\"write\""))
    assert_true(text.contains("\"decision\":\"allow\""))
    assert_eq(@audit.AuditLog::verify(log) catch { _ => fail("校验审计失败") }, None)
    let _ = @fs.remove(audit_path) catch { _ => () }
    engine_test_cleanup(db, db_path, agent_dir)
  })
}

///|
async test "E5：非流式模型调用写 llm_usage" {
  @async.with_task_group(group => {
    let port = @socket.TcpServer(@socket.Addr::new(0x7F000001, 0))
    let listen = port.addr.port()
    let bodies : Array[String] = []
    group.spawn_bg(() => {
      engine_fake_llm(
        port,
        [
          (
            #|{"choices":[{"message":{"content":"好"},"finish_reason":"stop"}],"usage":{"prompt_tokens":5,"completion_tokens":3}}
          ),
        ],
        bodies,
      )
    })
    @async.sleep(100)
    let (db, db_path) = engine_test_db("usage")
    let agent_dir = "/tmp/yanxin-engine-agent-usage"
    let agent = @agent-engine.Agent::create(
      db, agent_dir, "a4", "用量",
    ) catch {
      _ => fail("创建 Agent 失败")
    }
    let session = @agent-engine.Session::open(
      db, "a4", "qq", "u1", "companion",
    ) catch {
      _ => fail("打开会话失败")
    }
    ignore(
      @agent-engine.run_once(
        db,
        engine_gateway(listen) catch { _ => fail("解析网关配置失败") },
        fn(_) { "test-key" },
        agent,
        session,
        @agent-engine.Mode::builtin(@agent-engine.Companion),
        @agent-engine.ApprovalGate::new(@agent-engine.Normal),
        Map([]),
        "你好",
        @agent-engine.LoopConfig::new("default"),
      ) catch {
        _ => fail("Agent 循环失败")
      },
    )
    let row = db.query_row(
      "SELECT agent_id, provider, model, input_tokens, output_tokens, status FROM llm_usage LIMIT 1",
    ) catch {
      _ => fail("查询 usage 失败")
    }
    match row {
      Some(value) => {
        assert_eq(value.get_text(0), "a4")
        assert_eq(value.get_text(1), "a")
        assert_eq(value.get_text(2), "m1")
        assert_eq(value.get_int(3).to_int(), 5)
        assert_eq(value.get_int(4).to_int(), 3)
        assert_eq(value.get_text(5), "ok")
      }
      None => fail("没有写入 usage")
    }
    engine_test_cleanup(db, db_path, agent_dir)
  })
}

///|
async test "E5：流式模型调用也写 llm_usage（估算 token）" {
  @async.with_task_group(group => {
    let port = @socket.TcpServer(@socket.Addr::new(0x7F000001, 0))
    let listen = port.addr.port()
    let bodies : Array[String] = []
    group.spawn_bg(() => {
      let sse =
        #|data: {"choices":[{"delta":{"content":"流"}}]}
        #|data: {"choices":[{"delta":{"content":"式"}}]}
        #|data: [DONE]
        #|
      engine_fake_stream(port, sse, bodies)
    })
    @async.sleep(100)
    let (db, db_path) = engine_test_db("usage-stream")
    let agent_dir = "/tmp/yanxin-engine-agent-usage-stream"
    let agent = @agent-engine.Agent::create(
      db, agent_dir, "a5", "流式用量",
    ) catch {
      _ => fail("创建 Agent 失败")
    }
    let session = @agent-engine.Session::open(
      db, "a5", "web", "u1", "companion",
    ) catch {
      _ => fail("打开会话失败")
    }
    let reply = @agent-engine.run_stream(
      db,
      engine_gateway(listen) catch { _ => fail("解析网关配置失败") },
      fn(_) { "test-key" },
      agent,
      session,
      @agent-engine.Mode::builtin(@agent-engine.Companion),
      @agent-engine.ApprovalGate::new(@agent-engine.Normal),
      Map([]),
      "你好",
      fn(_) {  },
      @agent-engine.LoopConfig::new("default"),
    ) catch {
      _ => fail("流式运行失败")
    }
    assert_eq(reply.content(), "流式")
    assert_true(reply.output_tokens() > 0)
    let row = db.query_row(
      "SELECT provider, model, input_tokens, output_tokens, status FROM llm_usage LIMIT 1",
    ) catch {
      _ => fail("查询 usage 失败")
    }
    match row {
      Some(value) => {
        assert_eq(value.get_text(0), "a")
        assert_eq(value.get_text(1), "m1")
        assert_true(value.get_int(2).to_int() > 0)
        assert_true(value.get_int(3).to_int() > 0)
        assert_eq(value.get_text(4), "ok")
      }
      None => fail("流式没有写入 usage")
    }
    engine_test_cleanup(db, db_path, agent_dir)
  })
}
