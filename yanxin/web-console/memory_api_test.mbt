///|
/// 建一个带 memory 表的控制台（测试结束由调用方删目录）。
async fn memory_api_app(tag : String) -> (@web-console.ConsoleApp, String) {
  let dir = @fs.tmpdir(prefix="yanxin-console-memory-\{tag}-") catch {
    _ => fail("建临时目录失败")
  }
  let db = @storage.Db::open(dir + "/test.db") catch {
    _ => fail("打开数据库失败")
  }
  @storage.migrate(db, [
    @web-console.console_migration(),
    @memory.memory_migration(),
  ]) catch {
    _ => fail("迁移失败")
  }
  (@web-console.ConsoleApp::new(db, data_dir=dir), dir)
}

///|
async test "memories API：新建 / 检索 / 编辑 / 溯源 / 软删除 / 批次回滚" {
  let (app, dir) = memory_api_app("all")
  app.auth.set_admin("admin", "pw") catch {
    _ => fail("设置管理员失败")
  }
  let token = app.auth.create_session("admin") catch {
    _ => fail("创建会话失败")
  }
  let cookie = "yanxin_session=" + token
  // 新建
  let created = @web-console.handle_api(
    app,
    "POST",
    "/api/memories",
    Json::object({
      "agent_id": Json::string("a1"),
      "content": Json::string("群主喜欢猫"),
      "kind": Json::string("preference"),
      "importance": Json::number(80),
      "source_ref": Json::string("test:1"),
    }),
    cookie~,
    csrf=token,
  ) catch {
    _ => fail("新建记忆失败")
  }
  assert_eq(created.status, 200)
  assert_true(created.body.stringify().contains("群主喜欢猫"))
  let id_value = app.db.query_int("SELECT MAX(id) FROM memories") catch {
    _ => None
  }
  let id = match id_value {
    Some(value) => value
    None => fail("没有写入记忆")
  }
  // 检索（URL 编码的中文查询）
  let searched = @web-console.handle_api(
    app,
    "GET",
    "/api/memories?query=%E7%8C%AB",
    Json::null(),
    cookie~,
  ) catch {
    _ => fail("检索记忆失败")
  }
  assert_eq(searched.status, 200)
  assert_true(searched.body.stringify().contains("群主喜欢猫"))
  // 编辑
  let patched = @web-console.handle_api(
    app,
    "PATCH",
    "/api/memories",
    Json::object({
      "id": Json::number(id.to_double()),
      "content": Json::string("群主喜欢狗"),
      "importance": Json::number(90),
    }),
    cookie~,
    csrf=token,
  ) catch {
    _ => fail("编辑记忆失败")
  }
  assert_eq(patched.status, 200)
  let trace = @web-console.handle_api(
    app,
    "GET",
    "/api/memories/trace?id=" + id.to_string(),
    Json::null(),
    cookie~,
  ) catch {
    _ => fail("溯源失败")
  }
  assert_eq(trace.status, 200)
  assert_true(trace.body.stringify().contains("群主喜欢狗"))
  assert_true(trace.body.stringify().contains("test:1"))
  assert_true(trace.body.stringify().contains("\"deleted\":false"))
  // 导入一批 ReMe 记忆，列出批次并回滚
  let bucket = @memory.Bucket::get_or_create(
    app.db, "a1", @memory.Agent, "",
  ) catch {
    _ => fail("创建记忆桶失败")
  }
  let imported = @memory.import_reme_json(
    app.db,
    bucket,
    "[{\"content\":\"导入记忆一\",\"kind\":\"fact\",\"importance\":80},{\"content\":\"导入记忆二\"}]",
  ) catch {
    _ => fail("导入失败")
  }
  assert_eq(imported, 2)
  let batches = @web-console.handle_api(
    app, "GET", "/api/memories/imports", Json::null(), cookie~,
  ) catch {
    _ => fail("批次列表失败")
  }
  assert_eq(batches.status, 200)
  assert_true(batches.body.stringify().contains("reme"))
  let batch_id_value = app.db.query_int(
    "SELECT MAX(id) FROM memory_imports",
  ) catch {
    _ => None
  }
  let batch_id = match batch_id_value {
    Some(value) => value
    None => fail("没有导入批次")
  }
  let rolled = @web-console.handle_api(
    app,
    "POST",
    "/api/memories/rollback",
    Json::object({ "id": Json::number(batch_id.to_double()) }),
    cookie~,
    csrf=token,
  ) catch {
    _ => fail("批次回滚失败")
  }
  assert_eq(rolled.status, 200)
  assert_true(rolled.body.stringify().contains("\"deleted_count\":2"))
  let after_rollback = @web-console.handle_api(
    app,
    "GET",
    "/api/memories?query=%E5%AF%BC%E5%85%A5%E8%AE%B0%E5%BF%86",
    Json::null(),
    cookie~,
  ) catch {
    _ => fail("回滚后检索失败")
  }
  assert_false(after_rollback.body.stringify().contains("导入记忆一"))
  // 软删除手动创建的那条
  let deleted = @web-console.handle_api(
    app,
    "DELETE",
    "/api/memories",
    Json::object({ "id": Json::number(id.to_double()) }),
    cookie~,
    csrf=token,
  ) catch {
    _ => fail("删除记忆失败")
  }
  assert_eq(deleted.status, 200)
  let trace_after = @web-console.handle_api(
    app,
    "GET",
    "/api/memories/trace?id=" + id.to_string(),
    Json::null(),
    cookie~,
  ) catch {
    _ => fail("删除后溯源失败")
  }
  assert_true(trace_after.body.stringify().contains("\"deleted\":true"))
  let search_after = @web-console.handle_api(
    app,
    "GET",
    "/api/memories?query=%E7%8B%97",
    Json::null(),
    cookie~,
  ) catch {
    _ => fail("删除后检索失败")
  }
  assert_false(search_after.body.stringify().contains("群主喜欢狗"))
  app.db.close()
  @fs.rmdir(dir, recursive=true) catch {
    _ => ()
  }
}
