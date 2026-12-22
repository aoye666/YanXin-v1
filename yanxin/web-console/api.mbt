///|
/// API 处理结果。
pub struct ApiResult {
  status : Int32
  body : Json
  set_cookie : String?
}

///|
pub fn ApiResult::new(
  status : Int32,
  body : Json,
  set_cookie~ : String? = None,
) -> ApiResult {
  { status, body, set_cookie, }
}

///|
/// 控制台应用（API 层）。
pub struct ConsoleApp {
  db : @storage.Db
  auth : AuthStore
  data_dir : String
  terminal : TerminalBridge
}

///|
pub fn ConsoleApp::new(db : @storage.Db, data_dir~ : String = "") -> ConsoleApp {
  { db, auth: AuthStore::new(db), data_dir, terminal: TerminalBridge::new(), }
}

///|
fn body_bool(body : Json, key : String) -> Bool {
  match body {
    Object(map) =>
      match map.get(key) {
        Some(True) => true
        _ => false
      }
    _ => false
  }
}

///|
fn body_string(body : Json, key : String) -> String {
  match body {
    Object(map) =>
      match map.get(key) {
        Some(String(text)) => text
        _ => ""
      }
    _ => ""
  }
}

///|
fn count_table(db : @storage.Db, table : String) -> Int32 {
  let value = db.query_int("SELECT COUNT(*) FROM " + table) catch { _ => None }
  match value {
    Some(number) => number.to_int()
    None => 0
  }
}

///|
fn table_rows(db : @storage.Db, sql : String) -> Array[@storage.Row] {
  db.query_rows(sql) catch {
    _ => []
  }
}

///|
/// 总览统计。
fn handle_overview(app : ConsoleApp) -> Json {
  let accounts = count_table(app.db, "channel_accounts")
  let jobs = count_table(app.db, "scheduled_jobs")
  let memories = count_table(app.db, "memories")
  let agents = count_table(app.db, "agents")
  let tasks = count_table(app.db, "tasks")
  json_ok(
    Json::object({
      "accounts": Json::number(accounts.to_double()),
      "jobs": Json::number(jobs.to_double()),
      "memories": Json::number(memories.to_double()),
      "agents": Json::number(agents.to_double()),
      "tasks": Json::number(tasks.to_double()),
    }),
  )
}

///|
fn handle_agents_list(app : ConsoleApp) -> Json {
  let rows = table_rows(app.db, "SELECT id, name FROM agents ORDER BY id ASC")
  let items : Array[Json] = []
  for row in rows {
    items.push(
      Json::object({
        "id": Json::string(row.get_text(0)),
        "name": Json::string(row.get_text(1)),
      }),
    )
  }
  json_ok(Json::array(items))
}

///|
fn handle_accounts_list(app : ConsoleApp) -> Json {
  let rows = table_rows(
    app.db,
    "SELECT id, protocol, endpoint, agent, enabled FROM channel_accounts ORDER BY id ASC",
  )
  let items : Array[Json] = []
  for row in rows {
    items.push(
      Json::object({
        "id": Json::string(row.get_text(0)),
        "protocol": Json::string(row.get_text(1)),
        "endpoint": Json::string(row.get_text(2)),
        "agent": Json::string(row.get_text(3)),
        "enabled": Json::boolean(row.get_int(4) != 0L),
      }),
    )
  }
  json_ok(Json::array(items))
}

///|
fn handle_jobs_list(app : ConsoleApp) -> Json {
  let rows = table_rows(
    app.db,
    "SELECT id, name, kind, spec, enabled FROM scheduled_jobs ORDER BY id ASC",
  )
  let items : Array[Json] = []
  for row in rows {
    items.push(
      Json::object({
        "id": Json::string(row.get_text(0)),
        "name": Json::string(row.get_text(1)),
        "kind": Json::string(row.get_text(2)),
        "spec": Json::string(row.get_text(3)),
        "enabled": Json::boolean(row.get_int(4) != 0L),
      }),
    )
  }
  json_ok(Json::array(items))
}

///|
fn handle_memories_search(app : ConsoleApp, query : String) -> Json {
  let escaped = query.replace_all(old="'", new="''")
  let rows = table_rows(
    app.db,
    "SELECT id, kind, content, importance FROM memories WHERE deleted_at IS NULL AND content LIKE '%" +
    escaped +
    "%' ORDER BY id DESC LIMIT 50",
  )
  let items : Array[Json] = []
  for row in rows {
    items.push(
      Json::object({
        "id": Json::number(row.get_int(0).to_double()),
        "kind": Json::string(row.get_text(1)),
        "content": Json::string(row.get_text(2)),
        "importance": Json::number(row.get_int(3).to_double()),
      }),
    )
  }
  json_ok(Json::array(items))
}

///|
/// 日志：V1 的日志走文件 sink（`<data-dir>/logs/*.log`，JSON 行），没有 `logs` 表，
/// 所以这里直接 tail 最新的日志文件。
async fn handle_logs_query(app : ConsoleApp) -> Json {
  let entries = tail_logs(app.data_dir, 100)
  json_ok(Json::array(entries))
}

///|
/// 能力/插件：扫 `<data-dir>/plugins/<id>/manifest.json`（V1 现在的安装方式），
/// 而不是查 `plugins` 表——表只在走 plugin-system 注册流程时才有数据。
async fn handle_plugins_list(app : ConsoleApp) -> Json {
  let items = list_installed_plugins(app.data_dir)
  json_ok(Json::array(items))
}

///|
fn handle_system_info(app : ConsoleApp) -> Json {
  json_ok(
    Json::object({
      "name": Json::string("yanxin"),
      "version": Json::string("0.1.0"),
      "data_dir": Json::string(app.data_dir),
      "now": Json::number(@env.now().to_double()),
    }),
  )
}

///|
fn handle_tasks_list(app : ConsoleApp) -> Json {
  let rows = table_rows(
    app.db,
    "SELECT id, agent_id, title, state, workspace, created_at FROM tasks ORDER BY created_at DESC LIMIT 100",
  )
  let items : Array[Json] = []
  for row in rows {
    items.push(
      Json::object({
        "id": Json::string(row.get_text(0)),
        "agent_id": Json::string(row.get_text(1)),
        "title": Json::string(row.get_text(2)),
        "state": Json::string(row.get_text(3)),
        "workspace": Json::string(row.get_text(4)),
        "created_at": Json::number(row.get_int(5).to_double()),
      }),
    )
  }
  json_ok(Json::array(items))
}

///|
fn handle_sessions_list(app : ConsoleApp) -> Json {
  let rows = table_rows(
    app.db,
    "SELECT id, agent_id, channel, peer_id, mode, updated_at FROM sessions ORDER BY updated_at DESC LIMIT 100",
  )
  let items : Array[Json] = []
  for row in rows {
    items.push(
      Json::object({
        "id": Json::string(row.get_text(0)),
        "agent_id": Json::string(row.get_text(1)),
        "channel": Json::string(row.get_text(2)),
        "peer_id": Json::string(row.get_text(3)),
        "mode": Json::string(row.get_text(4)),
        "updated_at": Json::number(row.get_int(5).to_double()),
      }),
    )
  }
  json_ok(Json::array(items))
}

///|
fn handle_session_messages(app : ConsoleApp, session_id : String) -> Json {
  let escaped = session_id.replace_all(old="'", new="''")
  let base = "SELECT id, seq, role, content, tokens, created_at FROM messages WHERE session_id = '" +
    escaped +
    "' ORDER BY seq ASC LIMIT 200"
  let with_reasoning = "SELECT id, seq, role, content, tokens, created_at, reasoning FROM messages WHERE session_id = '" +
    escaped +
    "' ORDER BY seq ASC LIMIT 200"
  // 旧库可能尚无 reasoning 列，回退到不带它的查询。
  let mut has_reasoning = true
  let rows = table_rows(app.db, with_reasoning)
  let rows = if rows.length() == 0 {
    let fallback = table_rows(app.db, base)
    if fallback.length() > 0 {
      has_reasoning = false
    }
    fallback
  } else {
    rows
  }
  let items : Array[Json] = []
  for row in rows {
    let fields : Map[String, Json] = Map([
      ("id", Json::number(row.get_int(0).to_double())),
      ("seq", Json::number(row.get_int(1).to_double())),
      ("role", Json::string(row.get_text(2))),
      ("content", Json::string(row.get_text(3))),
      ("tokens", Json::number(row.get_int(4).to_double())),
      ("created_at", Json::number(row.get_int(5).to_double())),
    ])
    if has_reasoning {
      fields["reasoning"] = Json::string(row.get_text(6))
    }
    items.push(Json::object(fields))
  }
  json_ok(Json::array(items))
}

///|
/// 单个十六进制字符 → 数值；非法返回 -1。
fn hex_val(u : UInt16) -> Int32 {
  if u >= 48 && u <= 57 {
    (u - 48).to_int()
  } else if u >= 97 && u <= 102 {
    (u - 97 + 10).to_int()
  } else if u >= 65 && u <= 70 {
    (u - 65 + 10).to_int()
  } else {
    -1
  }
}

///|
/// percent-decode（%XX → 字节，+ → 空格），支持 UTF-8 多字节（中文文件名）。
pub fn url_decode(s : String) -> String {
  let out = StringBuilder()
  let pend : Array[Byte] = []
  let flush = fn() {
    if pend.length() > 0 {
      out.write_string(@utf8.decode(Bytes::from_array(pend)) catch { _ => "" })
      pend.clear()
    }
  }
  let mut i = 0
  while i < s.length() {
    let u = s[i]
    if u == 37 && i + 2 < s.length() {
      let a = hex_val(s[i + 1])
      let b = hex_val(s[i + 2])
      if a >= 0 && b >= 0 {
        pend.push((a * 16 + b).to_byte())
        i = i + 3
        continue
      }
    }
    flush()
    if u == 43 {
      out.write_string(" ")
      i = i + 1
    } else {
      match s.get_char(i) {
        Some(c) => {
          out.write_string("\{c}")
          i = i + (if c.to_int() > 0xFFFF { 2 } else { 1 })
        }
        None => i = i + 1
      }
    }
  }
  flush()
  out.to_string()
}

///|
/// body 里的 enabled（缺省 true）。
fn enabled_of(body : Json) -> Bool {
  match body {
    Object(map) =>
      match map.get("enabled") {
        Some(False) => false
        _ => true
      }
    _ => true
  }
}

///|
/// 从 path 中取查询参数（如 `/api/x?query=a&limit=10`），值做 URL 解码。
fn query_param(path : String, name : String) -> String {
  let query = match path.find("?") {
    Some(index) => path[index + 1:].to_owned()
    None => return ""
  }
  let prefix = name + "="
  match query.find(prefix) {
    Some(index) => {
      let start = index + prefix.length()
      let rest = query[start:]
      let raw = match rest.find("&") {
        Some(end) => rest[:end].to_owned()
        None => rest.to_owned()
      }
      url_decode(raw)
    }
    None => ""
  }
}

///|
/// `GET /api/wizard`：完整向导状态（含各步产物是否存在）。
async fn handle_wizard_state(app : ConsoleApp) -> Json {
  let state = wizard_state(app.db, app.data_dir)
  json_ok(state.to_json())
}

///|
fn require_auth(app : ConsoleApp, cookie : String) -> Bool {
  match parse_cookie(cookie, "yanxin_session") {
    Some(token) => app.auth.verify_session(token) catch { _ => false }
    None => false
  }
}

///|
/// CSRF 校验：接受「session token 本身」或「由它派生的 CSRF 值」。
///
/// 早期实现只认 `csrf == session_token`，但 session cookie 是 `HttpOnly`，
/// 浏览器 JS 读不到，于是页面上所有写操作都会 403。现在服务端渲染页面时
/// 把派生值写进 `<meta name="csrf-token">`，JS 读它并放到请求头里。
pub fn require_csrf(cookie : String, csrf : String) -> Bool {
  if csrf == "" {
    return false
  }
  match parse_cookie(cookie, "yanxin_session") {
    Some(token) => csrf == token || csrf == csrf_for_session(token)
    None => false
  }
}

///|
/// 统一 API 入口（纯函数，便于测试）。
///
/// `cookie` 是原始 `Cookie` 头；`csrf` 是 `X-CSRF-Token`；
/// `ip` 用于登录限流。
pub async fn handle_api(
  app : ConsoleApp,
  method : String,
  path : String,
  body : Json,
  cookie~ : String = "",
  csrf~ : String = "",
  ip~ : String = "127.0.0.1",
) -> ApiResult raise ConsoleError {
  let route = match match_route(method, path) {
    Some(name) => name
    None => return ApiResult::new(404, json_error("not_found"))
  }
  // 登录不需要会话；其余全部需要
  if route == "login" {
    if !app.auth.check_login_allowed(ip) {
      return ApiResult::new(429, json_error("too_many_attempts"))
    }
    let username = body_string(body, "username")
    let password = body_string(body, "password")
    let valid = app.auth.verify(username, password) catch { _ => false }
    if !valid {
      app.auth.record_login_failure(ip)
      return ApiResult::new(401, json_error("invalid_credentials"))
    }
    app.auth.reset_login_failures(ip)
    let token = app.auth.create_session(username) catch {
      _ => return ApiResult::new(500, json_error("session_error"))
    }
    return ApiResult::new(
      200,
      json_ok(Json::object({ "username": Json::string(username) })),
      set_cookie=Some(build_session_cookie(token)),
    )
  }
  // 向导状态查询不需要会话：首次启动时用户还没密码，但页面必须能知道
  // 「当前缺哪一步」。这里只暴露布尔状态与步骤名，不含任何凭据。
  //
  // async 调用会带隐式 `Error`（取消等），而 `handle_api` 的错误类型是
  // `ConsoleError`，所以这里就地收敛成 500，不向上抛。
  if route == "wizard_state" {
    let payload = handle_wizard_state(app) catch {
      _ => json_error("wizard_state_failed")
    }
    return ApiResult::new(200, payload)
  }
  // 首次初始化：还没有管理员时，允许**未登录**提交「设置管理员密码」这一步。
  // 否则第一次打开页面时既没密码可登、又进不去向导，直接死锁。
  let bootstrap_admin = route == "wizard_submit" &&
    body_string(body, "step") == "admin" &&
    count_table(app.db, "admin_users") == 0
  if !bootstrap_admin && !require_auth(app, cookie) {
    return ApiResult::new(401, json_error("unauthorized"))
  }
  if method != "GET" && !bootstrap_admin && !require_csrf(cookie, csrf) {
    return ApiResult::new(403, json_error("csrf_failed"))
  }
  match route {
    "logout" => {
      match parse_cookie(cookie, "yanxin_session") {
        Some(token) => app.auth.delete_session(token) catch { _ => () }
        None => ()
      }
      ApiResult::new(
        200,
        json_ok(Json::null()),
        set_cookie=Some(clear_session_cookie()),
      )
    }
    "overview" => ApiResult::new(200, handle_overview(app))
    "agents_list" => ApiResult::new(200, handle_agents_list(app))
    "accounts_list" => ApiResult::new(200, handle_accounts_list(app))
    "jobs_list" => ApiResult::new(200, handle_jobs_list(app))
    "memories_search" => {
      let query = match path.find("?") {
        Some(index) => path[index + 1:].to_owned()
        None => ""
      }
      let query_value = match query.find("query=") {
        Some(index) => query[index + 6:].to_owned()
        None => ""
      }
      ApiResult::new(200, handle_memories_search(app, query_value))
    }
    "logs_query" => {
      let payload = handle_logs_query(app) catch {
        _ => json_error("logs_failed")
      }
      ApiResult::new(200, payload)
    }
    "plugins_list" => {
      let payload = handle_plugins_list(app) catch {
        _ => json_error("plugins_failed")
      }
      ApiResult::new(200, payload)
    }
    "models_list" => {
      let items = list_model_options(app.data_dir) catch { _ => [] }
      ApiResult::new(200, json_ok(Json::array(items)))
    }
    "providers_list" => {
      let outcome = providers_action(app, "list", body) catch {
        _ => ActionOutcome::ActionErr("internal_error")
      }
      ApiResult::new(outcome.status(), outcome.to_json())
    }
    "providers_save" => {
      let outcome = providers_action(app, "save", body) catch {
        _ => ActionOutcome::ActionErr("internal_error")
      }
      ApiResult::new(outcome.status(), outcome.to_json())
    }
    "providers_delete" => {
      let outcome = providers_action(app, "delete", body) catch {
        _ => ActionOutcome::ActionErr("internal_error")
      }
      ApiResult::new(outcome.status(), outcome.to_json())
    }
    "providers_discover" => {
      let outcome = providers_action(app, "discover", body) catch {
        _ => ActionOutcome::ActionErr("internal_error")
      }
      ApiResult::new(outcome.status(), outcome.to_json())
    }
    "files_list" => {
      let outcome = browse_files(app, query_param(path, "path")) catch {
        _ => ActionOutcome::ActionErr("internal_error")
      }
      ApiResult::new(outcome.status(), outcome.to_json())
    }
    "mcp_list" => {
      let items = list_mcp_servers(app.data_dir) catch { _ => [] }
      ApiResult::new(200, json_ok(Json::array(items)))
    }
    "mcp_save" => {
      let outcome = save_mcp_server(
        app.data_dir,
        body_string(body, "name"),
        body_string(body, "transport"),
        body_string(body, "command"),
        body_string(body, "args"),
        body_string(body, "url"),
        body_string(body, "headers"),
        body_string(body, "risk"),
        enabled_of(body),
      ) catch {
        _ => ConfigErr("internal_error")
      }
      config_api_result(outcome)
    }
    "mcp_delete" => {
      let outcome = delete_mcp_server(app.data_dir, body_string(body, "name")) catch {
        _ => ConfigErr("internal_error")
      }
      config_api_result(outcome)
    }
    "mcp_test" => {
      let outcome = test_mcp_server(app.data_dir, body_string(body, "name")) catch {
        _ => ConfigErr("internal_error")
      }
      config_api_result(outcome)
    }
    "a2a_list" => {
      let items = list_a2a_agents(app.data_dir) catch { _ => [] }
      ApiResult::new(200, json_ok(Json::array(items)))
    }
    "a2a_save" => {
      let outcome = save_a2a_agent(
        app.data_dir,
        body_string(body, "name"),
        body_string(body, "base_url"),
        enabled_of(body),
      ) catch {
        _ => ConfigErr("internal_error")
      }
      config_api_result(outcome)
    }
    "a2a_delete" => {
      let outcome = delete_a2a_agent(app.data_dir, body_string(body, "name")) catch {
        _ => ConfigErr("internal_error")
      }
      config_api_result(outcome)
    }
    "a2a_test" => {
      let outcome = test_a2a_agent(app.data_dir, body_string(body, "name")) catch {
        _ => ConfigErr("internal_error")
      }
      config_api_result(outcome)
    }
    "a2a_token" => {
      let token = ensure_a2a_token(app.data_dir) catch { _ => "" }
      ApiResult::new(
        200,
        json_ok(Json::object({ "token": Json::string(token) })),
      )
    }
    "files_read" => {
      let outcome = files_action(app, "read", query_param(path, "path"), body) catch {
        _ => ActionOutcome::ActionErr("internal_error")
      }
      ApiResult::new(outcome.status(), outcome.to_json())
    }
    "files_write" => {
      let outcome = files_action(app, "write", body_string(body, "path"), body) catch {
        _ => ActionOutcome::ActionErr("internal_error")
      }
      ApiResult::new(outcome.status(), outcome.to_json())
    }
    "files_mkdir" => {
      let outcome = files_action(app, "mkdir", body_string(body, "path"), body) catch {
        _ => ActionOutcome::ActionErr("internal_error")
      }
      ApiResult::new(outcome.status(), outcome.to_json())
    }
    "files_delete" => {
      let outcome = files_action(app, "delete", body_string(body, "path"), body) catch {
        _ => ActionOutcome::ActionErr("internal_error")
      }
      ApiResult::new(outcome.status(), outcome.to_json())
    }
    "tasks_create" => {
      let outcome = create_task(app, body) catch {
        _ => ActionOutcome::ActionErr("internal_error")
      }
      ApiResult::new(outcome.status(), outcome.to_json())
    }
    "tasks_cancel" => {
      let outcome = cancel_task(app, body) catch {
        _ => ActionOutcome::ActionErr("internal_error")
      }
      ApiResult::new(outcome.status(), outcome.to_json())
    }
    "tasks_list" => ApiResult::new(200, handle_tasks_list(app))
    "sessions_list" => ApiResult::new(200, handle_sessions_list(app))
    "session_messages" =>
      ApiResult::new(200, handle_session_messages(app, query_param(path, "id")))
    "system_info" => ApiResult::new(200, handle_system_info(app))
    "wizard_submit" => {
      let step = body_string(body, "step")
      let result = wizard_submit(app.db, app.auth, app.data_dir, step, body) catch {
        _ => WizardErr("wizard_failed")
      }
      // 首次设完管理员密码后直接发一个会话，省掉"刚设完还要再登一次"。
      if bootstrap_admin && step == "admin" && result.status() == 200 {
        let username = body_string(body, "username")
        let user = if username == "" { "admin" } else { username }
        let token = app.auth.create_session(user) catch { _ => "" }
        if token != "" {
          return ApiResult::new(
            200,
            result.to_json(),
            set_cookie=Some(build_session_cookie(token)),
          )
        }
      }
      ApiResult::new(result.status(), result.to_json())
    }
    "agents_create" => {
      let outcome = create_agent(
        app,
        body_string(body, "id"),
        body_string(body, "name"),
      ) catch {
        _ => ConfigErr("internal_error")
      }
      config_api_result(outcome)
    }
    "persona_read" => {
      let outcome = read_persona(
        app,
        query_param(path, "agent_id"),
        query_param(path, "file"),
      ) catch {
        _ => ConfigErr("internal_error")
      }
      config_api_result(outcome)
    }
    "persona_write" => {
      let outcome = write_persona(
        app,
        body_string(body, "agent_id"),
        body_string(body, "file"),
        body_string(body, "content"),
      ) catch {
        _ => ConfigErr("internal_error")
      }
      config_api_result(outcome)
    }
    "agents_update" => {
      let outcome = rename_agent(
        app,
        body_string(body, "id"),
        body_string(body, "name"),
      ) catch {
        _ => ConfigErr("internal_error")
      }
      config_api_result(outcome)
    }
    "agents_delete" => {
      let outcome = delete_agent(app, body_string(body, "id")) catch {
        _ => ConfigErr("internal_error")
      }
      config_api_result(outcome)
    }
    "accounts_save" => {
      let id = body_string(body, "id")
      let protocol = body_string(body, "protocol")
      let agent = body_string(body, "agent")
      guard id != "" && protocol != "" && agent != "" else {
        return ApiResult::new(400, json_error("missing_fields"))
      }
      let escaped_id = id.replace_all(old="'", new="''")
      app.db.exec(
        "INSERT OR REPLACE INTO channel_accounts (id, protocol, endpoint, key_ref, agent, enabled, created_at, updated_at) VALUES ('" +
        escaped_id +
        "', '" +
        protocol.replace_all(old="'", new="''") +
        "', '" +
        body_string(body, "endpoint").replace_all(old="'", new="''") +
        "', '" +
        body_string(body, "key_ref").replace_all(old="'", new="''") +
        "', '" +
        agent.replace_all(old="'", new="''") +
        "', 1, " +
        @env.now().to_string() +
        ", " +
        @env.now().to_string() +
        ")",
      ) catch {
        _ => return ApiResult::new(500, json_error("save_account_failed"))
      }
      ApiResult::new(200, json_ok(Json::object({ "id": Json::string(id) })))
    }
    "chat_send" => {
      let agent_id = body_string(body, "agent_id")
      let peer_id = body_string(body, "peer_id")
      let content = body_string(body, "content")
      let mode_name = body_string(body, "mode")
      let mode_value = if mode_name == "" { "companion" } else { mode_name }
      let failures : Array[String] = []
      let outcome : ChatOutcome? = try {
        let value = send_message(
          app.db,
          app.data_dir,
          agent_id,
          peer_id,
          content,
          mode_name=mode_value,
        ) catch {
          e => raise e
        }
        Some(value)
      } catch {
        ChatError(message~) => {
          failures.push(message)
          None
        }
        _ => {
          failures.push("chat_failed")
          None
        }
      }
      match outcome {
        Some(value) => ApiResult::new(200, json_ok(value.to_json()))
        None => {
          let reason = if failures.length() > 0 {
            failures[0]
          } else {
            "chat_failed"
          }
          if reason == "no_provider" {
            ApiResult::new(503, json_error("no_provider"))
          } else {
            ApiResult::new(400, json_error(reason))
          }
        }
      }
    }
    "jobs_save" => {
      let id = body_string(body, "id")
      let name = body_string(body, "name")
      let kind_text = body_string(body, "kind")
      let spec = body_string(body, "spec")
      guard name != "" && kind_text != "" && spec != "" else {
        return ApiResult::new(400, json_error("missing_fields"))
      }
      let kind = @scheduler.JobKind::from_string(kind_text) catch {
        _ => return ApiResult::new(400, json_error("invalid_kind"))
      }
      let scheduler = @scheduler.Scheduler::new(app.db)
      let job_id = if id != "" { id } else { "job-" + @env.now().to_string() }
      let payload = body_string(body, "payload")
      let draft = @scheduler.Job::new(job_id, name, kind, spec, payload~)
      let next = draft.next_fire(
        @env.now().to_double(),
        scheduler.tz_offset_minutes(),
      ) catch {
        _ => return ApiResult::new(400, json_error("invalid_spec"))
      }
      let job = @scheduler.Job::new(
        job_id,
        name,
        kind,
        spec,
        payload~,
        next_fire_at=next,
      )
      scheduler.save(job) catch {
        _ => return ApiResult::new(500, json_error("save_job_failed"))
      }
      let next_value = match next {
        Some(value) => Json::number(value)
        None => Json::null()
      }
      ApiResult::new(
        200,
        json_ok(
          Json::object({
            "id": Json::string(job_id),
            "next_fire_at": next_value,
          }),
        ),
      )
    }
    _ => ApiResult::new(404, json_error("not_found"))
  }
}
