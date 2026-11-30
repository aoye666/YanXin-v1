///|
async fn setup_console_db(tag : String) -> @storage.Db {
  let db = temp_db(tag)
  db.exec(
    "CREATE TABLE IF NOT EXISTS agents (id TEXT PRIMARY KEY, name TEXT NOT NULL, persona_dir TEXT NOT NULL, created_at INTEGER NOT NULL, updated_at INTEGER NOT NULL);" +
    "CREATE TABLE IF NOT EXISTS sessions (id TEXT PRIMARY KEY, agent_id TEXT NOT NULL, channel TEXT NOT NULL, peer_id TEXT NOT NULL, mode TEXT NOT NULL, created_at INTEGER NOT NULL, updated_at INTEGER NOT NULL);" +
    "CREATE TABLE IF NOT EXISTS messages (id INTEGER PRIMARY KEY AUTOINCREMENT, session_id TEXT NOT NULL, seq INTEGER NOT NULL, role TEXT NOT NULL, content TEXT NOT NULL, tool_calls_json TEXT, tool_results_json TEXT, tokens INTEGER NOT NULL DEFAULT 0, created_at INTEGER NOT NULL);" +
    "CREATE TABLE IF NOT EXISTS tasks (id TEXT PRIMARY KEY, agent_id TEXT NOT NULL, session_id TEXT, title TEXT NOT NULL, state TEXT NOT NULL, workspace TEXT NOT NULL, created_at INTEGER NOT NULL, updated_at INTEGER NOT NULL);" +
    "CREATE TABLE IF NOT EXISTS scheduled_jobs (id TEXT PRIMARY KEY, name TEXT NOT NULL, kind TEXT NOT NULL, spec TEXT NOT NULL, payload TEXT NOT NULL DEFAULT '', window_json TEXT NOT NULL DEFAULT '', enabled INTEGER NOT NULL DEFAULT 1, next_fire_at INTEGER, last_fired_at INTEGER, created_at INTEGER NOT NULL, updated_at INTEGER NOT NULL);",
  ) catch {
    _ => fail("建表失败")
  }
  db
}

///|
async fn login_cookie(app : @web-console.ConsoleApp) -> (String, String) {
  app.auth.set_admin("admin", "pw") catch {
    _ => fail("设置管理员失败")
  }
  let login = @web-console.handle_api(
    app,
    "POST",
    "/api/login",
    Json::object({
      "username": Json::string("admin"),
      "password": Json::string("pw"),
    }),
  ) catch {
    _ => fail("登录失败")
  }
  let cookie = match login.set_cookie {
    Some(value) => value
    None => fail("缺少 Cookie")
  }
  let token = match @web-console.parse_cookie(cookie, "yanxin_session") {
    Some(value) => value
    None => fail("缺少 token")
  }
  (cookie, token)
}

///|
async test "api：会话 / 消息 / 任务列表" {
  let db = setup_console_db("lists")
  let app = @web-console.ConsoleApp::new(db)
  let (cookie, _token) = login_cookie(app)
  let now = @env.now().to_string()
  db.exec(
    "INSERT INTO agents (id, name, persona_dir, created_at, updated_at) VALUES ('a1', '研志', '/tmp', " +
    now +
    ", " +
    now +
    ")",
  ) catch {
    _ => fail("插 agent 失败")
  }
  db.exec(
    "INSERT INTO sessions (id, agent_id, channel, peer_id, mode, created_at, updated_at) VALUES ('s1', 'a1', 'milky', '10001', 'companion', " +
    now +
    ", " +
    now +
    ")",
  ) catch {
    _ => fail("插 session 失败")
  }
  db.exec(
    "INSERT INTO messages (session_id, seq, role, content, tokens, created_at) VALUES ('s1', 1, 'user', '你好', 2, " +
    now +
    ")",
  ) catch {
    _ => fail("插 message 失败")
  }
  db.exec(
    "INSERT INTO tasks (id, agent_id, session_id, title, state, workspace, created_at, updated_at) VALUES ('t1', 'a1', 's1', '测试任务', 'running', '/tmp', " +
    now +
    ", " +
    now +
    ")",
  ) catch {
    _ => fail("插 task 失败")
  }
  let sessions = @web-console.handle_api(
    app,
    "GET",
    "/api/sessions",
    Json::null(),
    cookie~,
  ) catch {
    _ => fail("会话列表失败")
  }
  assert_true(sessions.body.stringify().contains("s1"))
  let messages = @web-console.handle_api(
    app,
    "GET",
    "/api/sessions/messages?id=s1",
    Json::null(),
    cookie~,
  ) catch {
    _ => fail("消息列表失败")
  }
  assert_true(messages.body.stringify().contains("你好"))
  let tasks = @web-console.handle_api(
    app,
    "GET",
    "/api/tasks",
    Json::null(),
    cookie~,
  ) catch {
    _ => fail("任务列表失败")
  }
  assert_true(tasks.body.stringify().contains("测试任务"))
  db.close()
}

///|
async test "api：定时任务保存（interval）" {
  let db = setup_console_db("jobs")
  let app = @web-console.ConsoleApp::new(db)
  let (cookie, token) = login_cookie(app)
  let saved = @web-console.handle_api(
    app,
    "POST",
    "/api/jobs",
    Json::object({
      "name": Json::string("圆桌提醒"),
      "kind": Json::string("interval"),
      "spec": Json::string("60"),
    }),
    cookie~,
    csrf=token,
  ) catch {
    _ => fail("保存任务失败")
  }
  assert_eq(saved.status, 200)
  let list = @web-console.handle_api(
    app,
    "GET",
    "/api/jobs",
    Json::null(),
    cookie~,
  ) catch {
    _ => fail("任务列表失败")
  }
  assert_true(list.body.stringify().contains("圆桌提醒"))
  assert_true(list.body.stringify().contains("interval"))
  db.close()
}
