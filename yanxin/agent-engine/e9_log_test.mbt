///|
/// E9：agent-engine 接 foundation/log —— 关键节点有日志，但只记元数据。

///|
async test "E9：循环日志只记元数据，不落 prompt / 输出正文" {
  @async.with_task_group(group => {
    let bodies : Array[String] = []
    let base = start_fake_upstream(
      group,
      [(200, e3_chat_json("模型私密输出ABC"))],
      bodies,
    )
    @async.sleep(100)
    let path = "/tmp/yanxin-engine2-e9-\{@env.now()}.db"
    let _ = @fs.remove(path) catch { _ => () }
    let db = @storage.Db::open(path) catch { _ => fail("打开数据库失败") }
    @storage.migrate(db, [@agent-engine.agent_engine_migration()]) catch {
      _ => fail("迁移失败")
    }
    let agent = @agent-engine.Agent::create(
      db, "/tmp/yanxin-engine2-e9-persona", "e9", "日志",
    ) catch {
      _ => fail("创建 Agent 失败")
    }
    let session = @agent-engine.Session::open(
      db, agent.id(), "qq", "u1", "companion",
    ) catch {
      _ => fail("打开会话失败")
    }
    let sink = @log.MemorySink::new()
    let logger = @log.Logger::new(
      "agent-engine-test",
      sink=@log.LogSink::Memory(sink),
    )
    let reply = @agent-engine.run_once(
      db,
      e3_gateway(base),
      fn(_) { "test-key" },
      agent,
      session,
      @agent-engine.Mode::builtin(@agent-engine.Companion),
      @agent-engine.ApprovalGate::new(@agent-engine.Normal),
      Map([]),
      "用户私密输入XYZ",
      @agent-engine.LoopConfig::new("default"),
      logger=Some(logger),
    ) catch {
      _ => fail("Agent 循环失败")
    }
    assert_eq(reply.content(), "模型私密输出ABC")
    let lines = sink.lines()
    assert_true(lines.length() >= 2)
    let mut joined = ""
    for line in lines {
      joined = joined + line + "\n"
    }
    // 关键节点有日志事件。
    assert_true(joined.contains("context_assembled"))
    assert_true(joined.contains("model_called"))
    assert_true(joined.contains("\"agent_id\""))
    assert_true(joined.contains("\"session_id\""))
    // prompt 正文、模型输出正文一个都不许进日志。
    assert_false(joined.contains("XYZ"))
    assert_false(joined.contains("ABC"))
    db.close()
    let _ = @fs.remove(path) catch { _ => () }
  })
}
