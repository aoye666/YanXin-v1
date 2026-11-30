///|
/// 安全：单引号注入不能破坏 SQL（`escape_sql` 的关键回归）。
async test "安全：Agent 名称含单引号不破坏 SQL" {
  let db = temp_db("inject")
  let name = "'; DROP TABLE agents; --"
  let _ = @agent-engine.Agent::create(db, "/tmp/yanxin-ae-inject", "inj", name) catch {
    _ => fail("创建 Agent 失败")
  }
  let found = @agent-engine.Agent::find(db, "inj") catch {
    _ => fail("查询 Agent 失败")
  }
  match found {
    Some(agent) => assert_eq(agent.name(), name)
    None => fail("Agent 不存在")
  }
  // 表还在（没被 DROP）
  let tables = db.query_rows(
    "SELECT name FROM sqlite_master WHERE type='table' AND name='agents'",
  ) catch {
    _ => []
  }
  assert_eq(tables.length(), 1)
  drop_db(db)
}

///|
/// 安全：超长消息内容不崩（只受 SQLite 单条限制）。
async test "安全：超长消息内容可落库" {
  let db = temp_db("longmsg")
  let _ = @agent-engine.Agent::create(
    db, "/tmp/yanxin-ae-longmsg", "l1", "长消息",
  ) catch {
    _ => fail("创建 Agent 失败")
  }
  let session = @agent-engine.Session::open(db, "l1", "qq", "u", "companion") catch {
    _ => fail("打开会话失败")
  }
  let long_text = "x".repeat(100_000)
  let seq = @agent-engine.Session::append(
    db,
    session.id(),
    @agent-engine.Message::new(@agent-engine.User, long_text),
  ) catch {
    _ => fail("写入超长消息失败")
  }
  assert_eq(seq, 1)
  let messages = @agent-engine.Session::tail(db, session.id()) catch {
    _ => fail("读取失败")
  }
  assert_eq(messages[0].content.length(), 100_000)
  drop_db(db)
}

///|
/// 安全：`/deny` 模式下写操作必须被拒（审批门是唯一出口）。
test "安全：deny 模式拒绝一切写操作" {
  let gate = @agent-engine.ApprovalGate::new(@agent-engine.Deny)
  for operation in ["write_file", "shell", "rm -rf /"] {
    let decision = gate.decide(@agent-engine.Write, operation)
    assert_true(decision is @agent-engine.Deny(_))
  }
}
