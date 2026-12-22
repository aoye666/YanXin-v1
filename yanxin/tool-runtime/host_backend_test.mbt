///|
fn host_reply_result(reply : @plugin-system.HostReply) -> Json raise {
  match reply {
    @plugin-system.HostReply::Result(value) => value
    @plugin-system.HostReply::Error(message) =>
      fail("预期成功，却报错：\{message}")
  }
}

///|
fn host_reply_error(reply : @plugin-system.HostReply) -> String raise {
  match reply {
    @plugin-system.HostReply::Error(message) => message
    @plugin-system.HostReply::Result(value) =>
      fail("预期失败，却拿到结果：\{value.stringify()}")
  }
}

///|
async test "host 记忆后端：recall 结果字段与协议一致、按桶隔离" {
  let path = "/tmp/yanxin-tools-hostmem-\{@env.now()}.db"
  let db = @storage.Db::open(path) catch { _ => fail("打开数据库失败") }
  @storage.migrate(db, [@memory.memory_migration()]) catch {
    _ => fail("迁移失败")
  }
  let backend = @tool-runtime.memory_host_backend(db, "agent1")
  let write = backend(
    "write",
    Json::object({
      "scope": Json::string("agent"),
      "scope_id": Json::string(""),
      "kind": Json::string("fact"),
      "content": Json::string("用户喜欢猫"),
      "source": Json::string("plugin.test"),
      "visibility": Json::string("private"),
    }),
  ) catch {
    _ => fail("memory host write 失败")
  }
  assert_true(host_reply_result(write).stringify().contains("\"id\":"))
  let recall = backend(
    "recall",
    Json::object({
      "scope": Json::string("agent"),
      "scope_id": Json::string(""),
      "query": Json::string("猫"),
      "limit": Json::number(5),
    }),
  ) catch {
    _ => fail("memory host recall 失败")
  }
  let result = host_reply_result(recall)
  assert_true(result.stringify().contains("用户喜欢猫"))
  // 协议字段：id / kind / content / source / visibility / created_at
  for field in ["id", "kind", "content", "source", "visibility", "created_at"] {
    assert_true(result.stringify().contains("\"" + field + "\":"))
  }
  // 群桶隔离：群记忆不在 Agent 级召回里
  let group_write = backend(
    "write",
    Json::object({
      "scope": Json::string("group"),
      "scope_id": Json::string("g1"),
      "kind": Json::string("event"),
      "content": Json::string("群里聊过狗"),
      "source": Json::string("plugin.test"),
      "visibility": Json::string("group"),
    }),
  ) catch {
    _ => fail("group write 失败")
  }
  assert_true(host_reply_result(group_write).stringify().contains("\"id\":"))
  let agent_recall = backend(
    "recall",
    Json::object({
      "scope": Json::string("agent"),
      "scope_id": Json::string(""),
      "query": Json::string("狗"),
    }),
  ) catch {
    _ => fail("agent recall 失败")
  }
  assert_false(host_reply_result(agent_recall).stringify().contains("群里聊过狗"))
  let group_recall = backend(
    "recall",
    Json::object({
      "scope": Json::string("group"),
      "scope_id": Json::string("g1"),
      "query": Json::string("狗"),
    }),
  ) catch {
    _ => fail("group recall 失败")
  }
  assert_true(host_reply_result(group_recall).stringify().contains("群里聊过狗"))
  // 参数错误要回 Error，不落库
  let bad_scope = backend(
    "recall",
    Json::object({ "scope": Json::string("galaxy"), "query": Json::string("猫") }),
  ) catch {
    _ => fail("调用失败")
  }
  assert_true(host_reply_error(bad_scope).contains("scope"))
  let missing_content = backend(
    "write",
    Json::object({ "scope": Json::string("agent") }),
  ) catch {
    _ => fail("调用失败")
  }
  assert_true(host_reply_error(missing_content).contains("content"))
  db.close()
  @fs.remove(path) catch {
    _ => ()
  }
}
