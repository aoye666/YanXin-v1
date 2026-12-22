///|
/// 建一个带齐 console + agent-engine + channel 表的临时库。
///
/// 向导会同时碰 `admin_users`（console）、`agents`（agent-engine）、
/// `channel_accounts`（channel-gateway），缺一张表就会失败。
async fn wizard_db(tag : String) -> @storage.Db {
  let path = "/tmp/yanxin-wizard-\{tag}-\{@env.now()}.db"
  let _ = @fs.remove(path) catch { _ => () }
  let db = @storage.Db::open(path) catch { _ => fail("打开数据库失败") }
  @storage.migrate(db, [
    @web-console.console_migration(),
    @agent-engine.agent_engine_migration(),
  ]) catch {
    _ => fail("迁移失败")
  }
  // web-console 不依赖 channel-gateway，测试里手写最小表
  db.exec(
    "CREATE TABLE IF NOT EXISTS channel_accounts (id TEXT PRIMARY KEY, protocol TEXT NOT NULL, endpoint TEXT NOT NULL DEFAULT '', key_ref TEXT NOT NULL DEFAULT '', agent TEXT NOT NULL, enabled INTEGER NOT NULL DEFAULT 1, created_at INTEGER NOT NULL, updated_at INTEGER NOT NULL)",
  ) catch {
    _ => fail("建 channel_accounts 失败")
  }
  db
}

///|
/// 建一个空的临时数据目录。
async fn wizard_dir(tag : String) -> String {
  let dir = @fs.tmpdir(prefix="yanxin-wizard-dir-\{tag}-") catch {
    _ => fail("建临时目录失败")
  }
  dir
}

///|
/// 读向导结果里的状态（失败时直接 fail）。
fn expect_state(
  result : @web-console.WizardResult,
) -> @web-console.WizardState? {
  match result {
    @web-console.WizardOk(outcome) => Some(outcome.state)
    @web-console.WizardErr(message) => {
      println("向导失败：" + message)
      None
    }
  }
}

///|
async test "wizard：全新目录的初始状态是「缺管理员」" {
  let db = wizard_db("init")
  let dir = wizard_dir("init")
  let state = @web-console.wizard_state(db, dir)
  assert_true(state.needs_admin)
  assert_false(state.has_agent)
  assert_false(state.has_channel)
  assert_false(state.has_pack)
  assert_false(state.has_world)
  assert_false(state.completed)
  assert_eq(state.step, 1)
  db.close()
}

///|
async test "wizard：六步全流程 —— 改密 → 建 Agent → 装包 → 跳渠道 → 世界 → 完成" {
  let db = wizard_db("full")
  let dir = wizard_dir("full")
  let auth = @web-console.AuthStore::new(db)
  // 1. admin
  let step1 = @web-console.wizard_submit(
    db,
    auth,
    dir,
    "admin",
    Json::object({
      "username": Json::string("admin"),
      "password": Json::string("wizard123"),
    }),
  )
  let s1 = match expect_state(step1) {
    Some(v) => v
    None => fail("步骤 admin 失败")
  }
  assert_false(s1.needs_admin)
  assert_eq(s1.step, 2)
  // 改的密码要真能登录
  assert_true(auth.verify("admin", "wizard123") catch { _ => false })
  // 2. agent
  let step2 = @web-console.wizard_submit(
    db,
    auth,
    dir,
    "agent",
    Json::object({
      "id": Json::string("yanzhi"),
      "name": Json::string("研心"),
    }),
  )
  let s2 = match expect_state(step2) {
    Some(v) => v
    None => fail("步骤 agent 失败")
  }
  assert_true(s2.has_agent)
  // 2.5 上游（model）：写 config.yml
  let step_model = @web-console.wizard_submit(
    db,
    auth,
    dir,
    "model",
    Json::object({
      "name": Json::string("default"),
      "base_url": Json::string("https://api.example.com/v1"),
      "key_ref": Json::string("example_key"),
      "models": Json::string("demo-model"),
      "api_key": Json::string("{{SECRET_q626446e}}"),
    }),
  )
  let s_model = match expect_state(step_model) {
    Some(v) => v
    None => fail("步骤 model 失败")
  }
  assert_true(s_model.has_provider)
  assert_true(@fs.exists(dir + "/config.yml") catch { _ => false })
  assert_eq(s2.agents.length(), 1)
  assert_eq(s2.agents[0], "yanzhi")
  // 人格目录真的建出来了
  assert_true(@fs.exists(dir + "/agents/yanzhi/AGENTS.md") catch { _ => false })
  // 3. pack
  let step3 = @web-console.wizard_submit(db, auth, dir, "pack", Json::null())
  let s3 = match expect_state(step3) {
    Some(v) => v
    None => fail("步骤 pack 失败")
  }
  assert_true(s3.has_pack)
  assert_true(@fs.exists(dir + "/agents/yanzhi/AGENTS.md") catch { _ => false })
  // 4. channel：空提交视为跳过，不算错误
  let step4 = @web-console.wizard_submit(db, auth, dir, "channel", Json::null())
  match step4 {
    @web-console.WizardOk(_) => ()
    @web-console.WizardErr(message) =>
      fail("跳过渠道不应报错：" + message)
  }
  assert_false(@web-console.wizard_state(db, dir).has_channel)
  // 5. world
  let step5 = @web-console.wizard_submit(db, auth, dir, "world", Json::null())
  let s5 = match expect_state(step5) {
    Some(v) => v
    None => fail("步骤 world 失败")
  }
  assert_true(s5.has_world)
  let world_bytes = @fs.read_file(dir + "/agents/yanzhi/world.yml") catch {
    _ => fail("world.yml 没写出来")
  }
  let world_text = world_bytes.text() catch { _ => "" }
  assert_true(world_text.contains("template"))
  // 6. complete
  let step6 = @web-console.wizard_submit(
    db,
    auth,
    dir,
    "complete",
    Json::null(),
  )
  let s6 = match expect_state(step6) {
    Some(v) => v
    None => fail("步骤 complete 失败")
  }
  assert_true(s6.completed)
  assert_eq(s6.step, 7)
  assert_true(@web-console.is_wizard_completed(db))
  db.close()
}

///|
async test "wizard：渠道真正保存后 has_channel 变 true" {
  let db = wizard_db("channel")
  let dir = wizard_dir("channel")
  let auth = @web-console.AuthStore::new(db)
  let _ = @web-console.wizard_submit(
    db,
    auth,
    dir,
    "admin",
    Json::object({ "password": Json::string("wizard123") }),
  )
  let _ = @web-console.wizard_submit(
    db,
    auth,
    dir,
    "agent",
    Json::object({ "id": Json::string("yanzhi") }),
  )
  let result = @web-console.wizard_submit(
    db,
    auth,
    dir,
    "channel",
    Json::object({
      "id": Json::string("qq-main"),
      "protocol": Json::string("milky"),
      "endpoint": Json::string("ws://127.0.0.1:3000"),
      "agent": Json::string("yanzhi"),
    }),
  )
  let state = match expect_state(result) {
    Some(v) => v
    None => fail("向导失败")
  }
  assert_true(state.has_channel)
  db.close()
}

///|
async test "wizard：密码太短被拒，且不落库" {
  let db = wizard_db("short")
  let dir = wizard_dir("short")
  let auth = @web-console.AuthStore::new(db)
  let result = @web-console.wizard_submit(
    db,
    auth,
    dir,
    "admin",
    Json::object({ "password": Json::string("123") }),
  )
  match result {
    @web-console.WizardOk(_) => fail("短密码不应通过")
    @web-console.WizardErr(message) => assert_true(message.contains("6"))
  }
  assert_true(@web-console.wizard_state(db, dir).needs_admin)
  db.close()
}

///|
async test "wizard：未建 Agent 时不允许 complete" {
  let db = wizard_db("early")
  let dir = wizard_dir("early")
  let auth = @web-console.AuthStore::new(db)
  let _ = @web-console.wizard_submit(
    db,
    auth,
    dir,
    "admin",
    Json::object({ "password": Json::string("wizard123") }),
  )
  let result = @web-console.wizard_submit(
    db,
    auth,
    dir,
    "complete",
    Json::null(),
  )
  match result {
    @web-console.WizardOk(_) => fail("缺 Agent 时不应完成")
    @web-console.WizardErr(message) => assert_true(message.contains("Agent"))
  }
  assert_false(@web-console.is_wizard_completed(db))
  db.close()
}

///|
async test "wizard：未知步骤返回错误而不是 500" {
  let db = wizard_db("unknown")
  let dir = wizard_dir("unknown")
  let auth = @web-console.AuthStore::new(db)
  let result = @web-console.wizard_submit(db, auth, dir, "nope", Json::null())
  match result {
    @web-console.WizardOk(_) => fail("未知步骤不应成功")
    @web-console.WizardErr(message) => assert_true(message.contains("nope"))
  }
  db.close()
}

///|
async test "wizard：重复提交同一步幂等" {
  let db = wizard_db("idem")
  let dir = wizard_dir("idem")
  let auth = @web-console.AuthStore::new(db)
  for i = 0; i < 2; i = i + 1 {
    let _ = @web-console.wizard_submit(
      db,
      auth,
      dir,
      "agent",
      Json::object({ "id": Json::string("yanzhi") }),
    )
  }
  let state = @web-console.wizard_state(db, dir)
  assert_eq(state.agents.length(), 1)
  db.close()
}

///|
async test "wizard：GET /api/wizard 免登录可读，POST 需认证" {
  let db = wizard_db("api")
  let dir = wizard_dir("api")
  let app = @web-console.ConsoleApp::new(db, data_dir=dir)
  // 未登录读状态：应 200（否则首次初始化进不去）
  let state = @web-console.handle_api(app, "GET", "/api/wizard", Json::null()) catch {
    _ => fail("读取向导状态失败")
  }
  assert_eq(state.status, 200)
  assert_true(state.body.stringify().contains("needs_admin"))
  // 未登录提交：应 401
  let denied = @web-console.handle_api(
    app,
    "POST",
    "/api/wizard",
    Json::object({ "step": Json::string("agent") }),
  ) catch {
    _ => fail("调用失败")
  }
  assert_eq(denied.status, 401)
  // 首次启动的 admin 步骤是例外：没有管理员时允许未登录提交，
  // 否则第一次打开页面既没密码可登、也进不去向导。
  let bootstrap = @web-console.handle_api(
    app,
    "POST",
    "/api/wizard",
    Json::object({
      "step": Json::string("admin"),
      "username": Json::string("admin"),
      "password": Json::string("wizard123"),
    }),
  ) catch {
    _ => fail("调用失败")
  }
  assert_eq(bootstrap.status, 200)
  assert_true(bootstrap.set_cookie is Some(_))
  db.close()
}

///|
async test "wizard：登录后用派生 CSRF 能提交成功" {
  let db = wizard_db("csrf")
  let dir = wizard_dir("csrf")
  let app = @web-console.ConsoleApp::new(db, data_dir=dir)
  app.auth.set_admin("admin", "pw") catch {
    _ => fail("设置管理员失败")
  }
  let token = app.auth.create_session("admin") catch {
    _ => fail("创建会话失败")
  }
  let cookie_name = "yanxin_session"
  let cookie = cookie_name + "=" + token
  // 派生 CSRF 应当被接受（浏览器只能拿到这个值）
  let derived = @web-console.csrf_for_session(token)
  assert_true(derived != token)
  let ok = @web-console.handle_api(
    app,
    "POST",
    "/api/wizard",
    Json::object({ "step": Json::string("pack") }),
    cookie~,
    csrf=derived,
  ) catch {
    _ => fail("提交失败")
  }
  assert_eq(ok.status, 200)
  // 空 CSRF 仍然被拒
  let rejected = @web-console.handle_api(
    app,
    "POST",
    "/api/wizard",
    Json::object({ "step": Json::string("pack") }),
    cookie~,
  ) catch {
    _ => fail("提交失败")
  }
  assert_eq(rejected.status, 403)
  db.close()
}
