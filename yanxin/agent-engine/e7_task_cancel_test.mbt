///|
/// E7：任务中断 / 取消 API（带状态校验）。

///|
async fn e7_db(name : String) -> (@storage.Db, String) raise {
  // 每个用例一份独立的库与人格目录：测试是并发跑的，共用固定目录时
  // `Agent::create` 的 CreateNew 会互相撞（表现为随机的「创建 Agent 失败」）。
  let stamp = "\{name}-\{@env.now()}"
  let path = "/tmp/yanxin-engine2-e7-\{stamp}.db"
  let persona = "/tmp/yanxin-engine2-e7-persona-\{stamp}"
  let _ = @fs.remove(path) catch { _ => () }
  let db = @storage.Db::open(path) catch { _ => fail("打开数据库失败") }
  @storage.migrate(db, [@agent-engine.agent_engine_migration()]) catch {
    _ => fail("迁移失败")
  }
  let _ = @agent-engine.Agent::create(db, persona, "e7", "任务") catch {
    _ => fail("创建 Agent 失败")
  }
  (db, path)
}

///|
test "E7：终态判定" {
  assert_true(@agent-engine.Done.is_terminal())
  assert_true(@agent-engine.Failed.is_terminal())
  assert_true(@agent-engine.Cancelled.is_terminal())
  assert_false(@agent-engine.Pending.is_terminal())
  assert_false(@agent-engine.Running.is_terminal())
  assert_false(@agent-engine.Paused.is_terminal())
}

///|
async test "E7：取消 pending 任务返回取消前状态，重复取消报错" {
  let (db, path) = e7_db("cancel-pending")
  let task = @agent-engine.Task::create(db, "e7", None, "跑测试", "/tmp/ws") catch {
    _ => fail("创建任务失败")
  }
  let previous = @agent-engine.Task::cancel(db, task.id()) catch {
    _ => fail("取消失败")
  }
  assert_eq(previous.to_string(), "pending")
  let loaded = @agent-engine.Task::find(db, task.id()) catch {
    _ => fail("查询任务失败")
  }
  match loaded {
    Some(value) => assert_eq(value.state().to_string(), "cancelled")
    None => fail("任务不存在")
  }
  // 已取消的任务再取消：状态机拒绝，并给出明确错误。
  let outcome = try {
    let _ = @agent-engine.Task::cancel(db, task.id()) catch {
      e => raise e
    }
    "accepted"
  } catch {
    _ => "rejected"
  }
  assert_eq(outcome, "rejected")
  db.close()
  let _ = @fs.remove(path) catch { _ => () }
}

///|
async test "E7：running → paused → running → cancelled" {
  let (db, path) = e7_db("pause-resume")
  let task = @agent-engine.Task::create(db, "e7", None, "长任务", "/tmp/ws") catch {
    _ => fail("创建任务失败")
  }
  // pending 不能暂停（还没跑）。
  let early = try {
    @agent-engine.Task::pause(db, task.id()) catch { e => raise e }
    "accepted"
  } catch {
    _ => "rejected"
  }
  assert_eq(early, "rejected")
  @agent-engine.Task::transition(db, task.id(), @agent-engine.Running) catch {
    _ => fail("开始任务失败")
  }
  @agent-engine.Task::pause(db, task.id()) catch { _ => fail("暂停失败") }
  let paused = @agent-engine.Task::find(db, task.id()) catch {
    _ => fail("查询任务失败")
  }
  match paused {
    Some(value) => assert_eq(value.state().to_string(), "paused")
    None => fail("任务不存在")
  }
  @agent-engine.Task::resume(db, task.id()) catch { _ => fail("恢复失败") }
  let resumed = @agent-engine.Task::find(db, task.id()) catch {
    _ => fail("查询任务失败")
  }
  match resumed {
    Some(value) => assert_eq(value.state().to_string(), "running")
    None => fail("任务不存在")
  }
  let previous = @agent-engine.Task::cancel(db, task.id()) catch {
    _ => fail("取消失败")
  }
  assert_eq(previous.to_string(), "running")
  // 终态不能取消；也不能再恢复。
  let cancelled_again = try {
    let _ = @agent-engine.Task::cancel(db, task.id()) catch { e => raise e }
    "accepted"
  } catch {
    _ => "rejected"
  }
  assert_eq(cancelled_again, "rejected")
  let resume_cancelled = try {
    @agent-engine.Task::resume(db, task.id()) catch { e => raise e }
    "accepted"
  } catch {
    _ => "rejected"
  }
  assert_eq(resume_cancelled, "rejected")
  db.close()
  let _ = @fs.remove(path) catch { _ => () }
}

///|
async test "E7：已完成任务不能取消" {
  let (db, path) = e7_db("done")
  let task = @agent-engine.Task::create(db, "e7", None, "已完成", "/tmp/ws") catch {
    _ => fail("创建任务失败")
  }
  @agent-engine.Task::transition(db, task.id(), @agent-engine.Running) catch {
    _ => fail("开始任务失败")
  }
  @agent-engine.Task::transition(db, task.id(), @agent-engine.Done) catch {
    _ => fail("结束任务失败")
  }
  let outcome = try {
    let _ = @agent-engine.Task::cancel(db, task.id()) catch { e => raise e }
    "accepted"
  } catch {
    _ => "rejected"
  }
  assert_eq(outcome, "rejected")
  // 不存在的任务：报错而不是静默成功。
  let missing = try {
    let _ = @agent-engine.Task::cancel(db, "task-nope") catch { e => raise e }
    "accepted"
  } catch {
    _ => "rejected"
  }
  assert_eq(missing, "rejected")
  db.close()
  let _ = @fs.remove(path) catch { _ => () }
}
