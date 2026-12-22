///|
async test "api：登录 → 认证 → CSRF → 写 Agent → 读回" {
  let db = temp_db("api")
  db.exec(
    "CREATE TABLE IF NOT EXISTS agents (id TEXT PRIMARY KEY, name TEXT NOT NULL, persona_dir TEXT NOT NULL, created_at INTEGER NOT NULL, updated_at INTEGER NOT NULL)",
  ) catch {
    _ => fail("建 agents 表失败")
  }
  let dir = @fs.tmpdir(prefix="yanxin-api-agents-") catch {
    _ => fail("建临时目录失败")
  }
  let app = @web-console.ConsoleApp::new(db, data_dir=dir)
  app.auth.set_admin("admin", "pw") catch {
    _ => fail("设置管理员失败")
  }
  // 未登录
  let denied = @web-console.handle_api(
    app,
    "GET",
    "/api/overview",
    Json::null(),
  ) catch {
    _ => fail("调用失败")
  }
  assert_eq(denied.status, 401)
  // 登录
  let login = @web-console.handle_api(
    app,
    "POST",
    "/api/login",
    Json::object({
      "username": Json::string("admin"),
      "password": Json::string("pw"),
    }),
  ) catch {
    _ => fail("登录调用失败")
  }
  assert_eq(login.status, 200)
  let cookie = match login.set_cookie {
    Some(value) => value
    None => fail("缺少 Set-Cookie")
  }
  let token = match @web-console.parse_cookie(cookie, "yanxin_session") {
    Some(value) => value
    None => fail("Cookie 缺少 token")
  }
  // 登录后读总览
  let overview = @web-console.handle_api(
    app,
    "GET",
    "/api/overview",
    Json::null(),
    cookie~,
  ) catch {
    _ => fail("总览失败")
  }
  assert_eq(overview.status, 200)
  // 写操作无 CSRF
  let no_csrf = @web-console.handle_api(
    app,
    "POST",
    "/api/agents",
    Json::object({
      "id": Json::string("a1"),
      "name": Json::string("研志"),
      "mode": Json::string("companion"),
    }),
    cookie~,
  ) catch {
    _ => fail("写 Agent 失败")
  }
  assert_eq(no_csrf.status, 403)
  // 带 CSRF
  let created = @web-console.handle_api(
    app,
    "POST",
    "/api/agents",
    Json::object({
      "id": Json::string("a1"),
      "name": Json::string("研志"),
      "mode": Json::string("companion"),
    }),
    cookie~,
    csrf=token,
  ) catch {
    _ => fail("写 Agent 失败")
  }
  assert_eq(created.status, 200)
  let list = @web-console.handle_api(
    app,
    "GET",
    "/api/agents",
    Json::null(),
    cookie~,
  ) catch {
    _ => fail("读 Agent 失败")
  }
  assert_true(list.body.stringify().contains("a1"))
  @fs.rmdir(dir, recursive=true) catch {
    _ => ()
  }
  // 登出后会话失效
  let logout = @web-console.handle_api(
    app,
    "POST",
    "/api/logout",
    Json::null(),
    cookie~,
    csrf=token,
  ) catch {
    _ => fail("登出失败")
  }
  assert_eq(logout.status, 200)
  let after = @web-console.handle_api(
    app,
    "GET",
    "/api/overview",
    Json::null(),
    cookie~,
  ) catch {
    _ => fail("调用失败")
  }
  assert_eq(after.status, 401)
  db.close()
}

///|
async test "api：错误密码记录失败次数" {
  let db = temp_db("api-login")
  let app = @web-console.ConsoleApp::new(db)
  app.auth.set_admin("admin", "pw") catch {
    _ => fail("设置管理员失败")
  }
  for i = 0; i < 5; i = i + 1 {
    let result = @web-console.handle_api(
      app,
      "POST",
      "/api/login",
      Json::object({
        "username": Json::string("admin"),
        "password": Json::string("wrong"),
      }),
      ip="9.9.9.9",
    ) catch {
      _ => fail("登录调用失败")
    }
    assert_eq(result.status, 401)
  }
  let locked = @web-console.handle_api(
    app,
    "POST",
    "/api/login",
    Json::object({
      "username": Json::string("admin"),
      "password": Json::string("pw"),
    }),
    ip="9.9.9.9",
  ) catch {
    _ => fail("登录调用失败")
  }
  assert_eq(locked.status, 429)
  db.close()
}

///|
async test "api：初始化向导状态" {
  let db = temp_db("api-wizard")
  let app = @web-console.ConsoleApp::new(db)
  // 无管理员时 wizard 接口本身要求认证，先建管理员并登录
  app.auth.set_admin("admin", "pw") catch {
    _ => fail("设置管理员失败")
  }
  let token = app.auth.create_session("admin") catch {
    _ => fail("创建会话失败")
  }
  let cookie = "yanxin_session=" + token
  let state = @web-console.handle_api(
    app,
    "GET",
    "/api/wizard",
    Json::null(),
    cookie~,
  ) catch {
    _ => fail("向导状态失败")
  }
  assert_eq(state.status, 200)
  assert_true(state.body.stringify().contains("needs_admin"))
  db.close()
}
