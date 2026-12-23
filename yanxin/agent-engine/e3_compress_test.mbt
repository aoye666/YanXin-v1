///|
/// E3 自动摘要压缩的测试：小预算触发、落库、回滚、失败退化。
/// 临时文件统一 /tmp/yanxin-engine2-* 前缀，测试结束删掉。

///|
/// 假上游：按 `responses` 顺序逐个连接回响应（状态码 + JSON 体），
/// 并把收到的请求体记进 `bodies`。返回 OpenAI 兼容的 base_url。
async fn start_fake_upstream(
  group : @async.TaskGroup[Unit],
  responses : Array[(Int32, String)],
  bodies : Array[String],
) -> String raise {
  let upstream = @socket.TcpServer(@socket.Addr::new(0x7F000001, 0))
  let port = upstream.addr.port()
  group.spawn_bg(no_wait=true, () => {
    for response in responses {
      let (status, body) = response
      let (conn, _addr) = upstream.accept() catch { _ => return }
      let sc = @http.ServerConnection::new(conn)
      let _request = sc.read_request() catch { _ => return }
      let raw = sc.read_all() catch { _ => @utf8.encode("") }
      bodies.push(raw.text())
      let headers : Map[@http.CaseInsensitiveString, String] = Map([])
      headers[@http.CaseInsensitiveString("content-type")] = "application/json"
      sc.send_response(status, "OK", extra_headers=headers) catch { _ => return }
      sc.write(@utf8.encode(body)) catch { _ => () }
      sc.end_response() catch { _ => () }
      sc.close()
    }
    upstream.close()
  })
  "http://127.0.0.1:" + port.to_string() + "/v1"
}

///|
fn e3_gateway(base_url : String) -> @llm-gateway.GatewayConfig raise {
  @llm-gateway.parse_gateway_config(
    @json.parse(
      "{\"llm\":{\"providers\":[{\"name\":\"a\",\"base_url\":\"" +
      base_url +
      "\",\"key_ref\":\"k\",\"models\":[\"m1\"]}],\"models\":{\"default\":[{\"provider\":\"a\",\"model\":\"m1\"}]}}}",
    ),
  ) catch {
    _ => fail("解析网关配置失败")
  }
}

///|
fn e3_chat_json(content : String) -> String {
  "{\"choices\":[{\"message\":{\"content\":\"" +
  content +
  "\"},\"finish_reason\":\"stop\"}],\"usage\":{\"prompt_tokens\":5,\"completion_tokens\":3}}"
}

///|
/// 建库 + Agent + 会话，再预置 `count` 条历史消息（第1条…）；
/// 每条正文 = "第N条" + `pad` 个「旧」，token 数约为 pad + 3。
async fn e3_prepare(
  name : String,
  count : Int32,
  pad : Int32,
) -> (@storage.Db, String, @agent-engine.Agent, @agent-engine.Session) raise {
  let path = "/tmp/yanxin-engine2-e3-\{name}-\{@env.now()}.db"
  let _ = @fs.remove(path) catch { _ => () }
  let db = @storage.Db::open(path) catch { _ => fail("打开数据库失败") }
  @storage.migrate(db, [@agent-engine.agent_engine_migration()]) catch {
    _ => fail("迁移失败")
  }
  let agent = @agent-engine.Agent::create(
    db, "/tmp/yanxin-engine2-persona", "e3-\{name}", "压缩",
  ) catch {
    _ => fail("创建 Agent 失败")
  }
  let session = @agent-engine.Session::open(
    db, agent.id(), "qq", "u1", "companion",
  ) catch {
    _ => fail("打开会话失败")
  }
  for i in 0..<count {
    let role = if i % 2 == 0 {
      @agent-engine.User
    } else {
      @agent-engine.Assistant
    }
    // 每条 20 token：CJK 19 + 1 位 ASCII 数字折算。
    ignore(
      @agent-engine.Session::append(
        db,
        session.id(),
        @agent-engine.Message::new(role, "第" + (i + 1).to_string() + "条" +
          "旧".repeat(pad)),
      ) catch {
        _ => fail("预置历史失败")
      },
    )
  }
  (db, path, agent, session)
}

///|
async test "E3：历史超预算自动摘要并落库" {
  @async.with_task_group(group => {
    let bodies : Array[String] = []
    let base = start_fake_upstream(
      group,
      [(200, e3_chat_json("历史摘要")), (200, e3_chat_json("好"))],
      bodies,
    )
    @async.sleep(100)
    let (db, path, agent, session) = e3_prepare("auto", 10, 27)
    let reply = @agent-engine.run_once(
      db,
      e3_gateway(base),
      fn(_) { "test-key" },
      agent,
      session,
      @agent-engine.Mode::builtin(@agent-engine.Companion),
      @agent-engine.ApprovalGate::new(@agent-engine.Normal),
      Map([]),
      "你好",
      @agent-engine.LoopConfig::new("default")
        .with_budget(200)
        .with_compression(keep_recent=3),
    ) catch {
      _ => fail("Agent 循环失败")
    }
    assert_eq(reply.content(), "好")
    assert_eq(bodies.length(), 2)
    // 第一次调用是摘要（读到旧消息转录 + 压缩提示），第二次才是主对话。
    assert_true(bodies[0].contains("对话压缩器"))
    assert_true(bodies[0].contains("第1条"))
    assert_true(bodies[1].contains("历史摘要"))
    assert_false(bodies[1].contains("第1条"))
    assert_true(bodies[1].contains("第9条"))
    let list = @agent-engine.Compression::list(db, session.id()) catch {
      _ => fail("列出压缩失败")
    }
    assert_eq(list.length(), 1)
    assert_eq(list[0].from_seq(), 1)
    assert_eq(list[0].to_seq(), 8)
    assert_eq(list[0].summary(), "历史摘要")
    assert_true(list[0].tokens_before() > list[0].tokens_after())
    assert_eq(list[0].tokens_before(), 240)
    assert_eq(list[0].tokens_after(), 4)
    assert_false(list[0].reverted())
    db.close()
    let _ = @fs.remove(path) catch { _ => () }
  })
}

///|
async test "E3：回滚压缩后上下文恢复" {
  let (db, path, _agent, session) = e3_prepare("revert", 8, 17)
  let record = @agent-engine.Compression::record(
    db, session.id(), 1, 4, "历史摘要", 80, 4,
  ) catch {
    _ => fail("记录压缩失败")
  }
  let pairs = @agent-engine.Session::tail_with_seq(db, session.id()) catch {
    _ => fail("读取历史失败")
  }
  let compressed = @agent-engine.Compression::context_history(
    db, session.id(), pairs,
  ) catch {
    _ => fail("组装压缩上下文失败")
  }
  assert_eq(compressed.length(), 5)
  assert_true(compressed[0].content.contains("历史摘要"))
  assert_eq(compressed[1].content, "第5条" + "旧".repeat(17))
  // 回滚后摘要退出上下文，被压缩的原文重新可见。
  let summary = @agent-engine.Compression::revert(db, record.id()) catch {
    _ => fail("回滚失败")
  }
  assert_eq(summary, "历史摘要")
  let restored = @agent-engine.Compression::context_history(
    db, session.id(), pairs,
  ) catch {
    _ => fail("组装恢复上下文失败")
  }
  assert_eq(restored.length(), 8)
  assert_eq(restored[0].content, "第1条" + "旧".repeat(17))
  for message in restored {
    assert_false(message.content.contains("历史摘要"))
  }
  db.close()
  let _ = @fs.remove(path) catch { _ => () }
}

///|
async test "E3：摘要失败时退化为不压缩、对话继续" {
  @async.with_task_group(group => {
    let bodies : Array[String] = []
    let base = start_fake_upstream(
      group,
      [(400, "{\"error\":{\"message\":\"bad\"}}"), (200, e3_chat_json("好"))],
      bodies,
    )
    @async.sleep(100)
    let (db, path, agent, session) = e3_prepare("fail", 10, 27)
    let reply = @agent-engine.run_once(
      db,
      e3_gateway(base),
      fn(_) { "test-key" },
      agent,
      session,
      @agent-engine.Mode::builtin(@agent-engine.Companion),
      @agent-engine.ApprovalGate::new(@agent-engine.Normal),
      Map([]),
      "你好",
      @agent-engine.LoopConfig::new("default")
        .with_budget(200)
        .with_compression(keep_recent=3),
    ) catch {
      _ => fail("Agent 循环失败")
    }
    assert_eq(reply.content(), "好")
    assert_eq(bodies.length(), 2)
    let list = @agent-engine.Compression::list(db, session.id()) catch {
      _ => fail("列出压缩失败")
    }
    assert_eq(list.length(), 0)
    db.close()
    let _ = @fs.remove(path) catch { _ => () }
  })
}

///|
test "E3：LoopConfig 压缩开关默认跟随预算，可关闭" {
  let auto = @agent-engine.LoopConfig::new("default")
  assert_eq(auto.compress_threshold_tokens(), -1)
  let off = auto.without_compression()
  assert_eq(off.compress_threshold_tokens(), 0)
  let fixed = auto.with_compression(threshold_tokens=500, keep_recent=2)
  assert_eq(fixed.compress_threshold_tokens(), 500)
}
