///|
/// 建一个已迁移的临时数据库。
async fn temp_db(name : String) -> @storage.Db {
  let path = "/tmp/yanxin-ae-\{name}-\{@env.now().to_string()}.db"
  let _ = @fs.remove(path) catch { _ => () }
  let db = @storage.Db::open(path) catch { _ => fail("打开数据库失败") }
  @storage.migrate(db, [@agent-engine.agent_engine_migration()]) catch {
    _ => fail("迁移失败")
  }
  db
}

///|
fn drop_db(db : @storage.Db) -> Unit {
  db.close()
}

///|
async test "迁移：六张表都能建出来" {
  let db = temp_db("schema")
  let tables = db.query_rows(
    "SELECT name FROM sqlite_master WHERE type='table' ORDER BY name",
  ) catch {
    _ => fail("查询表失败")
  }
  let names : Array[String] = []
  for row in tables {
    names.push(row.get_text(0))
  }
  for
    expected in [
      "agents", "sessions", "messages", "tasks", "task_runs", "compressions",
    ] {
    assert_true(names.contains(expected))
  }
  drop_db(db)
}

///|
async test "迁移幂等：重复 apply 不重复执行" {
  let path = "/tmp/yanxin-ae-idempotent.db"
  let _ = @fs.remove(path) catch { _ => () }
  let db = @storage.Db::open(path) catch { _ => fail("打开数据库失败") }
  let migrations = [@agent-engine.agent_engine_migration()]
  @storage.migrate(db, migrations) catch {
    _ => fail("第一次迁移失败")
  }
  @storage.migrate(db, migrations) catch {
    _ => fail("第二次迁移失败")
  }
  let version = @storage.current_version(db) catch {
    _ => fail("查版本失败")
  }
  assert_eq(version, 1)
  db.close()
}

///|
test "Role 往返：四角色都能序列化/反序列化" {
  for
    role in [
      @agent-engine.System,
      @agent-engine.User,
      @agent-engine.Assistant,
      @agent-engine.Tool,
    ] {
    let text = role.to_string()
    let parsed = @agent-engine.Role::from_string(text) catch {
      _ => fail("解析失败")
    }
    assert_eq(parsed.to_string(), text)
  }
}

///|
test "Role 未知值报错" {
  let outcome = try {
    let _ = @agent-engine.Role::from_string("unknown")
    "accepted"
  } catch {
    _ => "rejected"
  }
  assert_eq(outcome, "rejected")
}

///|
test "消息往返序列化无损" {
  let message = @agent-engine.Message::new(@agent-engine.User, "你好")
    .with_tool_calls([Json::object({ "name": Json::string("shell") })])
    .with_tool_results([Json::object({ "stdout": Json::string("ok") })])
    .with_tokens(7)
  let json = message.to_json()
  let restored = @agent-engine.Message::from_json(json) catch {
    _ => fail("反序列化失败")
  }
  assert_eq(restored.role.to_string(), "user")
  assert_eq(restored.content, "你好")
  assert_eq(restored.tool_calls.length(), 1)
  assert_eq(restored.tool_results.length(), 1)
  assert_eq(restored.tokens, 7)
}

///|
async test "会话：open 幂等 + append 的 seq 连续" {
  let db = temp_db("session")
  let agent = @agent-engine.Agent::create(
    db, "/tmp/yanxin-ae-agent", "a1", "测试",
  ) catch {
    _ => fail("创建 Agent 失败")
  }
  assert_eq(agent.id(), "a1")
  let session = @agent-engine.Session::open(db, "a1", "qq", "u1", "companion") catch {
    _ => fail("打开会话失败")
  }
  let again = @agent-engine.Session::open(db, "a1", "qq", "u1", "companion") catch {
    _ => fail("再次打开会话失败")
  }
  assert_eq(again.id(), session.id())
  let seq1 = @agent-engine.Session::append(
    db,
    session.id(),
    @agent-engine.Message::new(@agent-engine.User, "第一句"),
  ) catch {
    _ => fail("追加消息失败")
  }
  let seq2 = @agent-engine.Session::append(
    db,
    session.id(),
    @agent-engine.Message::new(@agent-engine.Assistant, "回复"),
  ) catch {
    _ => fail("追加消息失败")
  }
  assert_eq(seq1, 1)
  assert_eq(seq2, 2)
  let messages = @agent-engine.Session::tail(db, session.id()) catch {
    _ => fail("读取消息失败")
  }
  assert_eq(messages.length(), 2)
  assert_eq(messages[0].content, "第一句")
  assert_eq(messages[1].content, "回复")
  // 只取最近 1 条
  let last = @agent-engine.Session::tail(db, session.id(), limit=1) catch {
    _ => fail("读取消息失败")
  }
  assert_eq(last.length(), 1)
  assert_eq(last[0].content, "回复")
  drop_db(db)
}

///|
async test "会话：重开数据库后 seq 继续单调" {
  let path = "/tmp/yanxin-ae-reopen.db"
  let _ = @fs.remove(path) catch { _ => () }
  let db = @storage.Db::open(path) catch { _ => fail("打开数据库失败") }
  @storage.migrate(db, [@agent-engine.agent_engine_migration()]) catch {
    _ => fail("迁移失败")
  }
  let _ = @agent-engine.Agent::create(
    db, "/tmp/yanxin-ae-agent2", "a2", "测试2",
  ) catch {
    _ => fail("创建 Agent 失败")
  }
  let session = @agent-engine.Session::open(db, "a2", "qq", "u2", "work") catch {
    _ => fail("打开会话失败")
  }
  let _ = @agent-engine.Session::append(
    db,
    session.id(),
    @agent-engine.Message::new(@agent-engine.User, "one"),
  ) catch {
    _ => fail("追加失败")
  }
  db.close()
  let db2 = @storage.Db::open(path) catch { _ => fail("重开数据库失败") }
  let seq = @agent-engine.Session::append(
    db2,
    session.id(),
    @agent-engine.Message::new(@agent-engine.User, "two"),
  ) catch {
    _ => fail("重开后追加失败")
  }
  assert_eq(seq, 2)
  db2.close()
}

///|
async test "Agent：创建人格目录与三件套" {
  let db = temp_db("agent")
  let agent = @agent-engine.Agent::create(
    db, "/tmp/yanxin-ae-persona", "persona1", "人格测试",
  ) catch {
    _ => fail("创建 Agent 失败")
  }
  for file in ["AGENTS.md", "SOUL.md", "USER.md"] {
    let path = agent.persona_dir() + "/" + file
    assert_true(@fs.exists(path) catch { _ => false })
  }
  let loaded = @agent-engine.Agent::find(db, "persona1") catch {
    _ => fail("查询 Agent 失败")
  }
  assert_true(loaded is Some(_))
  // 写一段人格，再读回
  let soul = agent.persona_dir() + "/SOUL.md"
  @fs.write_file(soul, @utf8.encode("我是测试人格")) catch {
    _ => fail("写人格失败")
  }
  let text = agent.persona_text("SOUL.md") catch {
    _ => fail("读人格失败")
  }
  assert_eq(text, "我是测试人格")
  drop_db(db)
}

///|
test "模式：四内置模板的权限与记忆差异" {
  let companion = @agent-engine.Mode::builtin(@agent-engine.Companion)
  assert_eq(companion.permission().to_string(), "read-write")
  assert_eq(companion.memory().to_string(), "agent-level")
  let group = @agent-engine.Mode::builtin(@agent-engine.Group)
  assert_eq(group.permission().to_string(), "read-only")
  assert_eq(group.memory().to_string(), "all")
  assert_eq(group.trigger(), "mention-or-keyword")
  assert_eq(@agent-engine.builtin_modes().length(), 4)
  let unknown = try {
    let _ = @agent-engine.builtin_mode("nope")
    "accepted"
  } catch {
    _ => "rejected"
  }
  assert_eq(unknown, "rejected")
}

///|
test "上下文组装：空历史只有固定注入" {
  let persona = [
    @agent-engine.Message::new(@agent-engine.System, "你叫小研"),
  ]
  let output = @agent-engine.assemble(
    @agent-engine.ContextInput::new(
      persona~,
      mode_prompt="陪伴模式",
      memory=[],
      history=[],
      budget_tokens=1000,
    ),
  )
  assert_eq(output.messages.length(), 2)
  assert_eq(output.dropped, 0)
  assert_true(output.tokens > 0)
}

///|
test "上下文组装：预算不足时丢弃最旧历史" {
  let persona = [@agent-engine.Message::new(@agent-engine.System, "人格")]
  let history : Array[@agent-engine.Message] = []
  for i in 0..<10 {
    history.push(
      @agent-engine.Message::new(@agent-engine.User, "消息" + i.to_string()),
    )
  }
  let output = @agent-engine.assemble(
    @agent-engine.ContextInput::new(
      persona~,
      mode_prompt="",
      memory=[],
      history~,
      budget_tokens=20,
    ),
  )
  assert_true(output.dropped > 0)
  let last = output.messages[output.messages.length() - 1]
  assert_eq(last.content, "消息9")
}

///|
test "工具结果截断：超限被标记" {
  let big = Json::object({ "stdout": Json::string("x".repeat(1000)) })
  let (truncated, was_truncated) = @agent-engine.truncate_tool_result(
    big,
    max_tokens=10,
  )
  assert_true(was_truncated)
  assert_true(truncated.stringify().contains("truncated"))
}

///|
test "工具结果截断：未超限原样返回" {
  let small = Json::object({ "ok": Json::boolean(true) })
  let (result, was_truncated) = @agent-engine.truncate_tool_result(
    small,
    max_tokens=1000,
  )
  assert_false(was_truncated)
  assert_eq(result.stringify(), small.stringify())
}

///|
async test "压缩：记录 → 列出 → 回滚" {
  let db = temp_db("compress")
  let _ = @agent-engine.Agent::create(
    db, "/tmp/yanxin-ae-compress", "c1", "压缩",
  ) catch {
    _ => fail("创建 Agent 失败")
  }
  let session = @agent-engine.Session::open(db, "c1", "qq", "u", "companion") catch {
    _ => fail("打开会话失败")
  }
  let record = @agent-engine.Compression::record(
    db,
    session.id(),
    1,
    10,
    "摘要",
    100,
    20,
  ) catch {
    _ => fail("记录压缩失败")
  }
  assert_true(record.id() > 0L)
  let list = @agent-engine.Compression::list(db, session.id()) catch {
    _ => fail("列出压缩失败")
  }
  assert_eq(list.length(), 1)
  assert_false(list[0].reverted())
  let summary = @agent-engine.Compression::revert(db, record.id()) catch {
    _ => fail("回滚失败")
  }
  assert_eq(summary, "摘要")
  let list2 = @agent-engine.Compression::list(db, session.id()) catch {
    _ => fail("列出压缩失败")
  }
  assert_true(list2[0].reverted())
  let outcome = try {
    let _ = @agent-engine.Compression::revert(db, record.id()) catch {
      e => raise e
    }
    "accepted"
  } catch {
    _ => "rejected"
  }
  assert_eq(outcome, "rejected")
  drop_db(db)
}

///|
test "任务状态机：合法与非法转移" {
  // 合法
  assert_true(@agent-engine.Pending.can_transition(@agent-engine.Running))
  assert_true(@agent-engine.Pending.can_transition(@agent-engine.Cancelled))
  assert_true(@agent-engine.Running.can_transition(@agent-engine.Done))
  assert_true(@agent-engine.Running.can_transition(@agent-engine.Failed))
  assert_true(@agent-engine.Running.can_transition(@agent-engine.Paused))
  assert_true(@agent-engine.Running.can_transition(@agent-engine.Cancelled))
  assert_true(@agent-engine.Paused.can_transition(@agent-engine.Running))
  assert_true(@agent-engine.Paused.can_transition(@agent-engine.Cancelled))
  // 非法
  assert_false(@agent-engine.Pending.can_transition(@agent-engine.Done))
  assert_false(@agent-engine.Pending.can_transition(@agent-engine.Paused))
  assert_false(@agent-engine.Done.can_transition(@agent-engine.Running))
  assert_false(@agent-engine.Failed.can_transition(@agent-engine.Running))
  assert_false(@agent-engine.Cancelled.can_transition(@agent-engine.Running))
}

///|
async test "任务：创建 → 转移 → 运行记录" {
  let db = temp_db("task")
  let _ = @agent-engine.Agent::create(db, "/tmp/yanxin-ae-task", "t1", "任务") catch {
    _ => fail("创建 Agent 失败")
  }
  let task = @agent-engine.Task::create(db, "t1", None, "跑测试", "/tmp/ws") catch {
    _ => fail("创建任务失败")
  }
  assert_eq(task.state().to_string(), "pending")
  @agent-engine.Task::transition(db, task.id(), @agent-engine.Running) catch {
    _ => fail("转移失败")
  }
  let loaded = @agent-engine.Task::find(db, task.id()) catch {
    _ => fail("查询任务失败")
  }
  match loaded {
    Some(value) => assert_eq(value.state().to_string(), "running")
    None => fail("任务不存在")
  }
  let run_id = @agent-engine.Task::start_run(db, task.id(), 1) catch {
    _ => fail("记录运行开始失败")
  }
  @agent-engine.Task::finish_run(db, run_id, 0, "完成") catch {
    _ => fail("记录运行结束失败")
  }
  @agent-engine.Task::transition(db, task.id(), @agent-engine.Done) catch {
    _ => fail("完成转移失败")
  }
  // 终态不能再转移
  let outcome = try {
    @agent-engine.Task::transition(db, task.id(), @agent-engine.Running) catch {
      e => raise e
    }
    "accepted"
  } catch {
    _ => "rejected"
  }
  assert_eq(outcome, "rejected")
  drop_db(db)
}

///|
test "审批门：normal 下读/写放行、危险需批准" {
  let gate = @agent-engine.ApprovalGate::new(@agent-engine.Normal)
  assert_true(gate.decide(@agent-engine.Read, "ls") is @agent-engine.Allow)
  assert_true(gate.decide(@agent-engine.Write, "write") is @agent-engine.Allow)
  assert_true(
    gate.decide(@agent-engine.Dangerous, "rm -rf")
    is @agent-engine.NeedsApproval(_),
  )
}

///|
test "审批门：plan 下写需批准" {
  let gate = @agent-engine.ApprovalGate::new(@agent-engine.Plan)
  assert_true(gate.decide(@agent-engine.Read, "ls") is @agent-engine.Allow)
  assert_true(
    gate.decide(@agent-engine.Write, "write") is @agent-engine.NeedsApproval(_),
  )
}

///|
test "审批门：deny 下写被拒绝" {
  let gate = @agent-engine.ApprovalGate::new(@agent-engine.Deny)
  assert_true(gate.decide(@agent-engine.Read, "ls") is @agent-engine.Allow)
  assert_true(
    gate.decide(@agent-engine.Write, "write") is @agent-engine.Deny(_),
  )
  assert_true(
    gate.decide(@agent-engine.Dangerous, "rm") is @agent-engine.Deny(_),
  )
}

///|
test "审批门：trust_all 连 deny 也放行（用户显式授信）" {
  let gate = @agent-engine.ApprovalGate::new(@agent-engine.Deny)
  assert_false(gate.is_trusted())
  let trusted = gate.trust_all()
  assert_true(trusted.is_trusted())
  assert_true(trusted.mode() is @agent-engine.Deny)
  assert_true(
    trusted.decide(@agent-engine.Write, "write") is @agent-engine.Allow,
  )
  assert_true(
    trusted.decide(@agent-engine.Dangerous, "rm -rf /") is @agent-engine.Allow,
  )
  // 未授信的同一个门仍然是只读
  assert_true(
    gate.decide(@agent-engine.Write, "write") is @agent-engine.Deny(_),
  )
}

///|
test "审批门：命令解析" {
  assert_true(@agent-engine.parse_command("/plan") is Some(@agent-engine.Plan))
  assert_true(
    @agent-engine.parse_command("/normal") is Some(@agent-engine.Normal),
  )
  assert_true(
    @agent-engine.parse_command("/approval") is Some(@agent-engine.Approval),
  )
  assert_true(@agent-engine.parse_command("/deny") is Some(@agent-engine.Deny))
  assert_true(@agent-engine.parse_command("你好") is None)
}

///|
test "工具调用解析：从 OpenAI 形状取 id/name/arguments" {
  let call = @json.parse(
    (
      #|{"id":"call_1","function":{"name":"shell","arguments":"{\"cmd\":\"ls\"}"}}
    ),
  )
  let (id, name, args) = @agent-engine.parse_tool_call(call) catch {
    _ => fail("解析工具调用失败")
  }
  assert_eq(id, "call_1")
  assert_eq(name, "shell")
  assert_eq(args.stringify(), "{\"cmd\":\"ls\"}")
}

///|
async test "Agent 循环：假上游下跑通一次对话" {
  @async.with_task_group(group => {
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
        #|{"choices":[{"message":{"content":"你好呀"},"finish_reason":"stop"}],"usage":{"prompt_tokens":5,"completion_tokens":3}}
      sc.write(@utf8.encode(body)) catch {
        _ => ()
      }
      sc.end_response() catch {
        _ => ()
      }
      sc.close()
      upstream.close()
    })
    @async.sleep(100)
    let upstream_base = "http://127.0.0.1:" + upstream_port.to_string() + "/v1"
    let gateway = @llm-gateway.parse_gateway_config(
      @json.parse(
        "{\"llm\":{\"providers\":[{\"name\":\"a\",\"base_url\":\"" +
        upstream_base +
        "\",\"key_ref\":\"k\",\"models\":[\"m1\"]}],\"models\":{\"default\":[{\"provider\":\"a\",\"model\":\"m1\"}]}}}",
      ),
    ) catch {
      _ => fail("解析网关配置失败")
    }
    let db = temp_db("loop")
    let agent = @agent-engine.Agent::create(
      db, "/tmp/yanxin-ae-loop", "loop1", "循环",
    ) catch {
      _ => fail("创建 Agent 失败")
    }
    let session = @agent-engine.Session::open(
      db, "loop1", "qq", "u1", "companion",
    ) catch {
      _ => fail("打开会话失败")
    }
    let mode = @agent-engine.Mode::builtin(@agent-engine.Companion)
    let gate = @agent-engine.ApprovalGate::new(@agent-engine.Normal)
    let tools : Map[String, @agent-engine.RegisteredTool] = Map([])
    let reply = @agent-engine.run_once(
      db,
      gateway,
      fn(_) { "test-key" },
      agent,
      session,
      mode,
      gate,
      tools,
      "你好",
      @agent-engine.LoopConfig::new("default"),
    ) catch {
      _ => fail("Agent 循环失败")
    }
    assert_eq(reply.content(), "你好呀")
    assert_eq(reply.tool_calls(), 0)
    assert_eq(reply.turns(), 0)
    assert_eq(reply.input_tokens(), 5)
    assert_eq(reply.output_tokens(), 3)
    // 用户消息 + 助手回复 都落库了
    let messages = @agent-engine.Session::tail(db, session.id()) catch {
      _ => fail("读取消息失败")
    }
    assert_eq(messages.length(), 2)
    assert_eq(messages[0].content, "你好")
    assert_eq(messages[1].content, "你好呀")
    drop_db(db)
  })
}

///|
async test "流式运行：分片回调 + 聚合落库" {
  @async.with_task_group(group => {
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
      headers[@http.CaseInsensitiveString("content-type")] = "text/event-stream"
      sc.send_response(200, "OK", extra_headers=headers) catch {
        _ => return
      }
      let body =
        #|data: {"choices":[{"delta":{"content":"你"}}]}
        #|data: {"choices":[{"delta":{"content":"好"}}]}
        #|data: [DONE]

      sc.write(@utf8.encode(body)) catch {
        _ => ()
      }
      sc.end_response() catch {
        _ => ()
      }
      sc.close()
      upstream.close()
    })
    @async.sleep(100)
    let upstream_base = "http://127.0.0.1:" + upstream_port.to_string() + "/v1"
    let gateway = @llm-gateway.parse_gateway_config(
      @json.parse(
        "{\"llm\":{\"providers\":[{\"name\":\"a\",\"base_url\":\"" +
        upstream_base +
        "\",\"key_ref\":\"k\",\"models\":[\"m1\"]}],\"models\":{\"default\":[{\"provider\":\"a\",\"model\":\"m1\"}]}}}",
      ),
    ) catch {
      _ => fail("解析网关配置失败")
    }
    let db = temp_db("stream")
    let agent = @agent-engine.Agent::create(
      db, "/tmp/yanxin-ae-stream", "s1", "流式",
    ) catch {
      _ => fail("创建 Agent 失败")
    }
    let session = @agent-engine.Session::open(db, "s1", "qq", "u1", "companion") catch {
      _ => fail("打开会话失败")
    }
    let mode = @agent-engine.Mode::builtin(@agent-engine.Companion)
    let chunks : Array[String] = []
    let reply = @agent-engine.run_stream(
      db,
      gateway,
      fn(_) { "test-key" },
      agent,
      session,
      mode,
      @agent-engine.ApprovalGate::new(@agent-engine.Normal),
      Map([]),
      "你好",
      fn(text) { chunks.push(text) },
      @agent-engine.LoopConfig::new("default"),
    ) catch {
      _ => fail("流式运行失败")
    }
    assert_eq(reply.content(), "你好")
    assert_eq(chunks.length(), 2)
    assert_eq(chunks[0], "你")
    assert_eq(chunks[1], "好")
    // 只有一条助手消息落库（不会把每个分片都落）
    let messages = @agent-engine.Session::tail(db, session.id()) catch {
      _ => fail("读取消息失败")
    }
    assert_eq(messages.length(), 2)
    assert_eq(messages[1].content, "你好")
    drop_db(db)
  })
}

///|
async test "run_stream：思维链落库 reasoning 列" {
  let upstream = @socket.TcpServer(@socket.Addr::new(0x7F000001, 0))
  let upstream_port = upstream.addr.port()
  @async.with_task_group(group => {
    group.spawn_bg(no_wait=true, () => {
      let (conn, _) = upstream.accept() catch { _ => return }
      let sc = @http.ServerConnection::new(conn)
      let _ = sc.read_request() catch { _ => return }
      let _ = sc.read_all() catch { _ => @utf8.encode("") }
      let headers : Map[@http.CaseInsensitiveString, String] = Map([])
      headers[@http.CaseInsensitiveString("content-type")] = "text/event-stream"
      sc.send_response(200, "OK", extra_headers=headers) catch {
        _ => return
      }
      let body =
        #|data: {"choices":[{"delta":{"reasoning_content":"先想"}}]}
        #|data: {"choices":[{"delta":{"content":"后答"}}]}
        #|data: [DONE]
        #|
      sc.write(@utf8.encode(body)) catch {
        _ => ()
      }
      sc.end_response() catch {
        _ => ()
      }
      sc.close()
      upstream.close()
    })
    @async.sleep(100)
    let db = @storage.Db::open("/tmp/yanxin-ae-think-\{@env.now()}.db") catch {
      _ => fail("打开数据库失败")
    }
    @storage.migrate(db, [
      @agent-engine.agent_engine_migration(),
      @agent-engine.agent_engine_reasoning_migration(),
    ]) catch {
      _ => fail("迁移失败")
    }
    let gateway = @llm-gateway.parse_gateway_config(
      @json.parse(
        "{\"llm\":{\"providers\":[{\"name\":\"a\",\"base_url\":\"http://127.0.0.1:" +
        upstream_port.to_string() +
        "/v1\",\"key_ref\":\"k\",\"models\":[\"m1\"]}],\"models\":{\"default\":[{\"provider\":\"a\",\"model\":\"m1\"}]}}}",
      ),
    ) catch {
      _ => fail("解析网关配置失败")
    }
    let agent = @agent-engine.Agent::create(
      db, "/tmp/yanxin-ae-think", "t1", "思考",
    ) catch {
      _ => fail("创建 Agent 失败")
    }
    let session = @agent-engine.Session::open(db, "t1", "qq", "u1", "companion") catch {
      _ => fail("打开会话失败")
    }
    let mode = @agent-engine.Mode::builtin(@agent-engine.Companion)
    let thinks : Array[String] = []
    let reply = @agent-engine.run_stream(
      db,
      gateway,
      fn(_) { "test-key" },
      agent,
      session,
      mode,
      @agent-engine.ApprovalGate::new(@agent-engine.Normal),
      Map([]),
      "hi",
      fn(_) {  },
      @agent-engine.LoopConfig::new("default"),
      on_think=fn(t) { thinks.push(t) },
    ) catch {
      _ => fail("流式运行失败")
    }
    assert_eq(reply.content(), "后答")
    assert_eq(thinks.length(), 1)
    assert_eq(thinks[0], "先想")
    let row = db.query_row(
      "SELECT reasoning FROM messages WHERE role = 'assistant' ORDER BY seq DESC LIMIT 1",
    ) catch {
      _ => fail("查询 reasoning 失败")
    }
    match row {
      Some(r) => assert_eq(r.get_text(0), "先想")
      None => fail("缺少助手消息")
    }
    drop_db(db)
  })
}

///|
async test "Session：create_new 每次都建新会话，find_by_id 能读回" {
  let db = @storage.Db::open("/tmp/yanxin-sess-new-\{@env.now()}.db") catch {
    _ => fail("打开数据库失败")
  }
  @storage.migrate(db, [
    @agent-engine.agent_engine_migration(),
    @agent-engine.agent_engine_reasoning_migration(),
  ]) catch {
    _ => fail("迁移失败")
  }
  let a = @agent-engine.Session::create_new(
    db, "ag", "web", "peer", "companion",
  ) catch {
    _ => fail("建会话失败")
  }
  let b = @agent-engine.Session::create_new(
    db, "ag", "web", "peer", "companion",
  ) catch {
    _ => fail("建会话失败")
  }
  assert_true(a.id() != b.id())
  // open 会复用同一 (agent, channel, peer, mode)
  let o1 = @agent-engine.Session::open(db, "ag", "web", "peer", "companion") catch {
    _ => fail("open 失败")
  }
  let o2 = @agent-engine.Session::open(db, "ag", "web", "peer", "companion") catch {
    _ => fail("open 失败")
  }
  assert_eq(o1.id(), o2.id())
  // find_by_id 读回
  let found = @agent-engine.Session::find_by_id(db, b.id()) catch { _ => None }
  match found {
    Some(s) => assert_eq(s.id(), b.id())
    None => fail("find_by_id 找不到新会话")
  }
  drop_db(db)
}
