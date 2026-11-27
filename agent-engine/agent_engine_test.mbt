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
