///|
async test "审计：登录失败与关键写操作进 foundation/audit 哈希链" {
  let dir = @fs.tmpdir(prefix="yanxin-console-audit-") catch {
    _ => fail("建临时目录失败")
  }
  let db = @storage.Db::open(dir + "/test.db") catch {
    _ => fail("打开数据库失败")
  }
  @storage.migrate(db, [
    @web-console.console_migration(),
    @channel-gateway.channel_migration(),
    @memory.memory_migration(),
  ]) catch {
    _ => fail("迁移失败")
  }
  let app = @web-console.ConsoleApp::new(db, data_dir=dir)
  app.auth.set_admin("admin", "pw") catch {
    _ => fail("设置管理员失败")
  }
  // 登录失败也必须留痕
  let failed_login = @web-console.handle_api(
    app,
    "POST",
    "/api/login",
    Json::object({
      "username": Json::string("admin"),
      "password": Json::string("wrong-password"),
    }),
  ) catch {
    _ => fail("登录调用失败")
  }
  assert_eq(failed_login.status, 401)
  let token = app.auth.create_session("admin") catch {
    _ => fail("创建会话失败")
  }
  let cookie = "yanxin_session=" + token
  // 记忆新建 + 删除
  let created = @web-console.handle_api(
    app,
    "POST",
    "/api/memories",
    Json::object({
      "agent_id": Json::string("a1"),
      "content": Json::string("审计测试记忆"),
    }),
    cookie~,
    csrf=token,
  ) catch {
    _ => fail("新建记忆失败")
  }
  assert_eq(created.status, 200)
  let memory_id_value = app.db.query_int("SELECT MAX(id) FROM memories") catch {
    _ => None
  }
  let memory_id = match memory_id_value {
    Some(value) => value
    None => fail("没有写入记忆")
  }
  let deleted = @web-console.handle_api(
    app,
    "DELETE",
    "/api/memories",
    Json::object({ "id": Json::number(memory_id.to_double()) }),
    cookie~,
    csrf=token,
  ) catch {
    _ => fail("删除记忆失败")
  }
  assert_eq(deleted.status, 200)
  // provider 新增
  let provider = @web-console.handle_api(
    app,
    "POST",
    "/api/providers",
    Json::object({
      "name": Json::string("auditp"),
      "base_url": Json::string("https://api.example.com/v1"),
      "models": Json::string("m1"),
      "api_key": Json::string("sk-audit-secret"),
      "protocol": Json::string("openai"),
    }),
    cookie~,
    csrf=token,
  ) catch {
    _ => fail("保存 provider 失败")
  }
  assert_eq(provider.status, 200)
  // 渠道账号
  let account = @web-console.handle_api(
    app,
    "POST",
    "/api/accounts",
    Json::object({
      "id": Json::string("audit-qq"),
      "protocol": Json::string("qq-official"),
      "endpoint": Json::string("production"),
      "key_ref": Json::string("audit-qq-key"),
      "agent": Json::string("a1"),
    }),
    cookie~,
    csrf=token,
  ) catch {
    _ => fail("保存渠道账号失败")
  }
  assert_eq(account.status, 200)
  // 插件启停
  @fs.mkdir(dir + "/plugins/demo", recursive=true, allow_exist=true) catch {
    _ => fail("建插件目录失败")
  }
  @fs.write_file(
    dir + "/plugins/demo/manifest.json",
    @utf8.encode("{\"id\":\"demo\",\"enabled\":false}"),
  ) catch {
    _ => fail("写插件 manifest 失败")
  }
  let plugin = @web-console.handle_api(
    app,
    "PATCH",
    "/api/plugins",
    Json::object({
      "id": Json::string("demo"),
      "enabled": Json::boolean(true),
    }),
    cookie~,
    csrf=token,
  ) catch {
    _ => fail("插件启停失败")
  }
  assert_eq(plugin.status, 200)
  // 读审计链
  let log = @audit.AuditLog::new(dir + "/audit.jsonl")
  let text = @audit.AuditLog::read_all(log) catch { _ => "" }
  assert_true(text.contains("console.write"))
  assert_true(text.contains("\"action\":\"login\""))
  assert_true(text.contains("\"status\":401"))
  assert_true(text.contains("\"action\":\"memories_create\""))
  assert_true(text.contains("\"action\":\"memories_delete\""))
  assert_true(text.contains("\"action\":\"providers_save\""))
  assert_true(text.contains("\"action\":\"accounts_save\""))
  assert_true(text.contains("\"action\":\"plugins_update\""))
  // 请求体里的密钥 / 密码绝不能进审计
  assert_false(text.contains("sk-audit-secret"))
  assert_false(text.contains("wrong-password"))
  assert_eq(@audit.AuditLog::verify(log) catch { _ => Some(-1) }, None)
  app.db.close()
  @fs.rmdir(dir, recursive=true) catch {
    _ => ()
  }
}
