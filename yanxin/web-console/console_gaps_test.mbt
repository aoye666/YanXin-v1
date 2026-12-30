///|
/// W6–W11 + M8 关键路径测试。

///|
async fn gaps_app(tag : String) -> (@web-console.ConsoleApp, String, String) {
  let db = temp_db(tag)
  let dir = @fs.tmpdir(prefix="yanxin-gaps-\{tag}-") catch {
    _ => fail("建临时目录失败")
  }
  let app = @web-console.ConsoleApp::new(db, data_dir=dir)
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
  (app, cookie, token)
}

///|
async fn gaps_call(
  app : @web-console.ConsoleApp,
  method : String,
  path : String,
  body : Json,
  cookie : String,
  token : String,
) -> @web-console.ApiResult {
  @web-console.handle_api(
    app,
    method,
    path,
    body,
    cookie~,
    csrf=token,
  ) catch {
    _ => fail("API 调用失败：" + path)
  }
}

///|
async test "W6：系统设置 / 安全设置读写与校验" {
  let (app, cookie, token) = gaps_app("settings")
  let sys = gaps_call(app, "GET", "/api/settings", Json::null(), cookie, token)
  assert_eq(sys.status, 200)
  assert_true(sys.body.stringify().contains("127.0.0.1"))
  let saved = gaps_call(
    app,
    "POST",
    "/api/settings",
    Json::object({ "timezone": Json::string("UTC"), "log_level": Json::string("debug") }),
    cookie,
    token,
  )
  assert_eq(saved.status, 200)
  let readback = gaps_call(app, "GET", "/api/settings", Json::null(), cookie, token)
  assert_true(readback.body.stringify().contains("UTC"))
  assert_true(readback.body.stringify().contains("debug"))
  let sec = gaps_call(app, "GET", "/api/security", Json::null(), cookie, token)
  assert_true(sec.body.stringify().contains("\"csp_nonce\":true"))
  let sec_saved = gaps_call(
    app,
    "POST",
    "/api/security",
    Json::object({
      "session_ttl_days": Json::number(3.0),
      "login_max_failures": Json::number(4.0),
      "login_lock_minutes": Json::number(2.0),
    }),
    cookie,
    token,
  )
  assert_eq(sec_saved.status, 200)
  let sec_bad = gaps_call(
    app,
    "POST",
    "/api/security",
    Json::object({ "session_ttl_days": Json::number(99.0) }),
    cookie,
    token,
  )
  assert_eq(sec_bad.status, 400)
  let sec_now = gaps_call(app, "GET", "/api/security", Json::null(), cookie, token)
  assert_true(sec_now.body.stringify().contains("\"session_ttl_days\":3"))
  // 安全设置生效：登录失败达到 4 次即限流（直接压测限流器，避免重复跑 PBKDF2）。
  let active = @web-console.load_security_settings(app.db)
  for i = 0; i < active.login_max_failures; i = i + 1 {
    app.auth.record_login_failure(
      "10.0.0.9",
      max_failures=active.login_max_failures,
      lock_ms=(active.login_lock_minutes * 60_000).to_uint64(),
    )
  }
  assert_true(!app.auth.check_login_allowed("10.0.0.9"))
  app.db.close()
}

///|
async test "W6：备份创建 / 列表 / 恢复到独立目录，拒绝路径穿越" {
  let (app, cookie, token) = gaps_app("backup")
  let created = gaps_call(
    app,
    "POST",
    "/api/backups",
    Json::object({ "name": Json::string("snap-1") }),
    cookie,
    token,
  )
  assert_eq(created.status, 200)
  assert_true(created.body.stringify().contains("snap-1"))
  let listed = gaps_call(app, "GET", "/api/backups", Json::null(), cookie, token)
  assert_eq(listed.status, 200)
  assert_true(listed.body.stringify().contains("snap-1"))
  let restored = gaps_call(
    app,
    "POST",
    "/api/backups/restore",
    Json::object({ "name": Json::string("snap-1") }),
    cookie,
    token,
  )
  assert_eq(restored.status, 200)
  assert_true(restored.body.stringify().contains("/restores/snap-1-"))
  let bad = gaps_call(
    app,
    "POST",
    "/api/backups",
    Json::object({ "name": Json::string("../escape") }),
    cookie,
    token,
  )
  assert_eq(bad.status, 400)
  app.db.close()
}

///|
async test "W7/W8：插件页面 iframe 宿主与 PageMeta「其他」兜底" {
  let (app, cookie, token) = gaps_app("pluginpages")
  let plugin_dir = app.data_dir + "/plugins/world-demo"
  @fs.mkdir(plugin_dir + "/console_pages", recursive=true, allow_exist=true) catch {
    _ => fail("建插件目录失败")
  }
  @fs.write_file(
    plugin_dir + "/manifest.json",
    @utf8.encode(
      #|{"id":"world-demo","name":"世界","version":"1.0.0","permissions":[],"capabilities":[],"consolePages":[{"id":"world","title":"世界页","path":"index.html"}]}
    ),
    append=false,
    create_mode=@fs.CreateMode::CreateOrTruncate,
    permission=384,
  ) catch {
    _ => fail("写 manifest 失败")
  }
  let pages = gaps_call(app, "GET", "/api/plugin-pages", Json::null(), cookie, token)
  assert_eq(pages.status, 200)
  assert_true(pages.body.stringify().contains("world-demo"))
  assert_true(pages.body.stringify().contains("\"group\":\"其他\""))
  assert_true(pages.body.stringify().contains("/plugin-pages/world-demo/index.html"))
  let host = @web-console.plugin_page_host_html("world-demo", "nonce123", "csrf1")
  assert_true(host.contains("yanxin-plugin:ready"))
  assert_true(host.contains("yanxin-plugin:context"))
  assert_true(host.contains("nonce=\"nonce123\""))
  let extra = [
    @web-console.PageMeta::from_json(
      Json::object({
        "id": Json::string("plugin:world"),
        "title": Json::string("世界页"),
        "group": Json::null(),
        "order": Json::number(10.0),
      }),
    ),
  ]
  let merged = @web-console.merge_pages(@web-console.builtin_pages(), extra)
  let html = @web-console.nav_html_from_pages(merged)
  assert_true(html.contains(">其他<"))
  assert_true(html.contains("data-page=\"plugin:world\""))
  assert_true(@web-console.nav_meta_json(merged).stringify().contains("\"order\":10"))
  app.db.close()
}

///|
async test "W9：任务恢复与运行记录/产物" {
  let (app, cookie, token) = gaps_app("tasks")
  let now = @env.now().to_string()
  app.db.exec(
    "CREATE TABLE IF NOT EXISTS agents (id TEXT PRIMARY KEY, name TEXT NOT NULL, persona_dir TEXT NOT NULL, created_at INTEGER NOT NULL, updated_at INTEGER NOT NULL);" +
    "CREATE TABLE IF NOT EXISTS tasks (id TEXT PRIMARY KEY, agent_id TEXT NOT NULL, session_id TEXT, title TEXT NOT NULL, state TEXT NOT NULL, workspace TEXT NOT NULL, created_at INTEGER NOT NULL, updated_at INTEGER NOT NULL);" +
    "CREATE TABLE IF NOT EXISTS task_runs (id INTEGER PRIMARY KEY AUTOINCREMENT, task_id TEXT NOT NULL, attempt INTEGER NOT NULL, started_at INTEGER NOT NULL, finished_at INTEGER, exit_code INTEGER, summary TEXT);",
  ) catch {
    _ => fail("建表失败")
  }
  let ws = app.data_dir + "/workspaces/a1"
  @fs.mkdir(ws, recursive=true, allow_exist=true) catch {
    _ => fail("建工作区失败")
  }
  @fs.write_file(
    ws + "/result.txt",
    @utf8.encode("ok"),
    append=false,
    create_mode=@fs.CreateMode::CreateOrTruncate,
    permission=384,
  ) catch {
    _ => fail("写产物失败")
  }
  app.db.exec(
    "INSERT INTO agents (id, name, persona_dir, created_at, updated_at) VALUES ('a1','研志','/tmp'," +
    now +
    "," +
    now +
    ");" +
    "INSERT INTO tasks (id, agent_id, session_id, title, state, workspace, created_at, updated_at) VALUES ('t1','a1',NULL,'测试任务','paused','" +
    ws +
    "'," +
    now +
    "," +
    now +
    ");" +
    "INSERT INTO task_runs (task_id, attempt, started_at, finished_at, exit_code, summary) VALUES ('t1',1," +
    now +
    "," +
    now +
    ",0,'done');",
  ) catch {
    _ => fail("插任务失败")
  }
  let artifacts = gaps_call(
    app,
    "GET",
    "/api/tasks/artifacts?id=t1",
    Json::null(),
    cookie,
    token,
  )
  assert_eq(artifacts.status, 200)
  assert_true(artifacts.body.stringify().contains("result.txt"))
  assert_true(artifacts.body.stringify().contains("\"done\""))
  let resumed = gaps_call(
    app,
    "POST",
    "/api/tasks/resume",
    Json::object({ "id": Json::string("t1") }),
    cookie,
    token,
  )
  assert_eq(resumed.status, 200)
  assert_true(resumed.body.stringify().contains("\"state\":\"running\""))
  app.db.close()
}

///|
async test "W10/M8：附件上传读取、模式切换字段与 console 可见性" {
  let (app, cookie, token) = gaps_app("attachments")
  let uploaded = gaps_call(
    app,
    "POST",
    "/api/attachments",
    Json::object({
      "name": Json::string("note.txt"),
      "content": Json::string("附件内容"),
    }),
    cookie,
    token,
  )
  assert_eq(uploaded.status, 200)
  let stored = match uploaded.body {
    Object(map) =>
      match map.get("data") {
        Some(Object(data)) =>
          match data.get("path") {
            Some(String(path)) => path
            _ => fail("缺少 path")
          }
        _ => fail("缺少 data")
      }
    _ => fail("响应不是对象")
  }
  let read = gaps_call(
    app,
    "GET",
    "/api/attachments/read?path=" + stored,
    Json::null(),
    cookie,
    token,
  )
  assert_eq(read.status, 200)
  assert_true(read.body.stringify().contains("附件内容"))
  let context = @web-console.attachment_context(app.data_dir, [stored])
  assert_true(context.contains("[附件："))
  assert_true(context.contains("附件内容"))
  let escaped = gaps_call(
    app,
    "GET",
    "/api/attachments/read?path=../../etc/passwd",
    Json::null(),
    cookie,
    token,
  )
  assert_eq(escaped.status, 400)
  let options = gaps_call(
    app,
    "GET",
    "/api/memories/options",
    Json::null(),
    cookie,
    token,
  )
  assert_eq(options.status, 200)
  assert_true(options.body.stringify().contains("\"console\""))
  let js = @web-console.app_js()
  assert_true(js.contains("'console'"))
  assert_true(js.contains("chat-mode"))
  assert_true(js.contains("chat-file"))
  assert_true(js.contains("renderPluginPage"))
  assert_true(js.contains("yanxin-plugin:ready"))
  assert_true(js.contains("/api/tasks/resume"))
  assert_true(js.contains("/api/backups/restore"))
  app.db.close()
}

///|
test "W11：CSP nonce 与插件 iframe 例外" {
  let plain = @web-console.security_headers()
  assert_true(plain.get("X-Frame-Options") is Some("DENY"))
  let csp = match plain.get("Content-Security-Policy") {
    Some(value) => value
    None => fail("缺少 CSP")
  }
  assert_true(csp.contains("frame-ancestors 'none'"))
  let nonce = @web-console.csp_nonce()
  let with_nonce = @web-console.security_headers(nonce=nonce)
  let with_nonce_csp = match with_nonce.get("Content-Security-Policy") {
    Some(value) => value
    None => fail("缺少 CSP")
  }
  assert_true(with_nonce_csp.contains("'nonce-" + nonce + "'"))
  assert_true(with_nonce_csp.contains("frame-src 'self'"))
  let frame = @web-console.security_headers(nonce=nonce, plugin_frame=true)
  assert_true(frame.get("X-Frame-Options") is Some("SAMEORIGIN"))
  let frame_csp = match frame.get("Content-Security-Policy") {
    Some(value) => value
    None => fail("缺少 CSP")
  }
  assert_true(frame_csp.contains("frame-ancestors 'self'"))
  let shell = @web-console.render_shell(nonce=nonce)
  assert_true(shell.contains("<script nonce=\"" + nonce + "\""))
  assert_true(shell.contains("nav-meta"))
}
