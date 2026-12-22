///|
/// 建一个带 agents 表的临时库 + 可写数据目录 + 已登录会话。
/// 返回 (app, cookie, csrf, dir)；csrf 直接用 session token（require_csrf 认可）。
async fn persona_app(
  tag : String,
) -> (@web-console.ConsoleApp, String, String, String) {
  let db = @storage.Db::open("/tmp/yanxin-persona-\{tag}-\{@env.now()}.db") catch {
    _ => fail("打开数据库失败")
  }
  @storage.migrate(db, [
    @web-console.console_migration(),
    @agent-engine.agent_engine_migration(),
  ]) catch {
    _ => fail("迁移失败")
  }
  let dir = @fs.tmpdir(prefix="yanxin-persona-dir-\{tag}-") catch {
    _ => fail("建临时目录失败")
  }
  let app = @web-console.ConsoleApp::new(db, data_dir=dir)
  app.auth.set_admin("admin", "pw") catch {
    _ => fail("设置管理员失败")
  }
  let token = app.auth.create_session("admin") catch {
    _ => fail("创建会话失败")
  }
  let cookie = "yanxin_session=" + token
  (app, cookie, token, dir)
}

///|
async test "personas：新建 Agent 生成人格三件套，读写 / 重命名 / 删除全链路" {
  let (app, cookie, csrf, dir) = persona_app("full")
  let created = @web-console.handle_api(
    app,
    "POST",
    "/api/agents",
    Json::object({ "id": Json::string("p1"), "name": Json::string("人格一") }),
    cookie~,
    csrf~,
  ) catch {
    _ => fail("调用失败")
  }
  assert_eq(created.status, 200)
  assert_true(@fs.exists(dir + "/agents/p1/SOUL.md") catch { _ => false })
  // 读（初始为空）
  let read = @web-console.handle_api(
    app,
    "GET",
    "/api/agents/persona?agent_id=p1&file=SOUL.md",
    Json::null(),
    cookie~,
  ) catch {
    _ => fail("调用失败")
  }
  assert_eq(read.status, 200)
  // 写
  let wrote = @web-console.handle_api(
    app,
    "POST",
    "/api/agents/persona",
    Json::object({
      "agent_id": Json::string("p1"),
      "file": Json::string("SOUL.md"),
      "content": Json::string("你是温柔的人格。"),
    }),
    cookie~,
    csrf~,
  ) catch {
    _ => fail("调用失败")
  }
  assert_eq(wrote.status, 200)
  let read2 = @web-console.handle_api(
    app,
    "GET",
    "/api/agents/persona?agent_id=p1&file=SOUL.md",
    Json::null(),
    cookie~,
  ) catch {
    _ => fail("调用失败")
  }
  assert_true(read2.body.stringify().contains("温柔"))
  // 重命名
  let renamed = @web-console.handle_api(
    app,
    "POST",
    "/api/agents/update",
    Json::object({ "id": Json::string("p1"), "name": Json::string("新名") }),
    cookie~,
    csrf~,
  ) catch {
    _ => fail("调用失败")
  }
  assert_eq(renamed.status, 200)
  // 删除
  let deleted = @web-console.handle_api(
    app,
    "POST",
    "/api/agents/delete",
    Json::object({ "id": Json::string("p1") }),
    cookie~,
    csrf~,
  ) catch {
    _ => fail("调用失败")
  }
  assert_eq(deleted.status, 200)
  assert_false(@fs.exists(dir + "/agents/p1") catch { _ => false })
  @fs.rmdir(dir, recursive=true) catch {
    _ => ()
  }
}

///|
async test "personas：白名单外 / 越界文件拒绝，未知 Agent 拒绝" {
  let (app, cookie, csrf, dir) = persona_app("bad")
  let created = @web-console.handle_api(
    app,
    "POST",
    "/api/agents",
    Json::object({ "id": Json::string("p1"), "name": Json::string("x") }),
    cookie~,
    csrf~,
  ) catch {
    _ => fail("调用失败")
  }
  assert_eq(created.status, 200)
  for bad_file in ["evil.md", "../../etc/passwd", "SOUL.md/../../x"] {
    let r = @web-console.handle_api(
      app,
      "POST",
      "/api/agents/persona",
      Json::object({
        "agent_id": Json::string("p1"),
        "file": Json::string(bad_file),
        "content": Json::string("x"),
      }),
      cookie~,
      csrf~,
    ) catch {
      _ => fail("调用失败")
    }
    assert_eq(r.status, 400)
  }
  let unknown = @web-console.handle_api(
    app,
    "GET",
    "/api/agents/persona?agent_id=nope&file=SOUL.md",
    Json::null(),
    cookie~,
  ) catch {
    _ => fail("调用失败")
  }
  assert_eq(unknown.status, 400)
  @fs.rmdir(dir, recursive=true) catch {
    _ => ()
  }
}
