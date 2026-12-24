///|
/// E8：单次循环的多次落库在同一事务里完成。
///
/// 一轮 assistant + 工具结果由 Session::append_batch 一次提交：
/// 1. seq 连续递增，无跳号；
/// 2. 其中一条写入失败时整批回滚，不留半截历史。
async fn e8_db(name : String) -> (@storage.Db, String) {
  let stamp = "\{name}-\{@env.now()}"
  let path = "/tmp/yanxin-e8-\{stamp}.db"
  let _ = @fs.remove(path) catch { _ => () }
  let db = @storage.Db::open(path) catch { _ => fail("打开数据库失败") }
  @storage.migrate(db, [@agent-engine.agent_engine_migration()]) catch {
    _ => fail("迁移失败")
  }
  let _ = @agent-engine.Agent::create(
    db,
    "/tmp/yanxin-e8-persona-\{stamp}",
    "e8",
    "事务",
  ) catch {
    _ => fail("创建 Agent 失败")
  }
  (db, path)
}

///|
async test "E8：append_batch 一次事务写入多条消息，seq 连续" {
  let (db, path) = e8_db("ok")
  let session = @agent-engine.Session::open(db, "s1", "web", "u1", "companion") catch {
    _ => fail("打开会话失败")
  }
  let first = @agent-engine.Session::append(
    db,
    session.id(),
    @agent-engine.Message::new(@agent-engine.User, "你好"),
  ) catch {
    _ => fail("写入首条失败")
  }
  let batch = [
    @agent-engine.Message::new(@agent-engine.Assistant, "我来查一下"),
    @agent-engine.Message::new(@agent-engine.Tool, "{\"ok\":true}"),
    @agent-engine.Message::new(@agent-engine.Assistant, "查完了"),
  ]
  let seqs = @agent-engine.Session::append_batch(db, session.id(), batch) catch {
    _ => fail("批量写入失败")
  }
  assert_eq(seqs.length(), 3)
  assert_eq(seqs[0], first + 1)
  assert_eq(seqs[1], first + 2)
  assert_eq(seqs[2], first + 3)
  let tail = @agent-engine.Session::tail(db, session.id(), limit=10) catch {
    _ => fail("读取历史失败")
  }
  assert_eq(tail.length(), 4)
  db.close()
  let _ = @fs.remove(path) catch { _ => () }
}

///|
async test "E8：append_batch 空数组不开事务" {
  let (db, path) = e8_db("empty")
  let session = @agent-engine.Session::open(db, "s1", "web", "u1", "companion") catch {
    _ => fail("打开会话失败")
  }
  let seqs = @agent-engine.Session::append_batch(db, session.id(), []) catch {
    _ => fail("空批次不应失败")
  }
  assert_eq(seqs.length(), 0)
  db.close()
  let _ = @fs.remove(path) catch { _ => () }
}
