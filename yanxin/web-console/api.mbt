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
fn handle_logs_query(app : ConsoleApp) -> Json {
  let rows = table_rows(
    app.db,
    "SELECT id, level, module, message, created_at FROM logs ORDER BY id DESC LIMIT 100",
  )
  let items : Array[Json] = []
  for row in rows {
    items.push(
      Json::object({
        "id": Json::number(row.get_int(0).to_double()),
        "level": Json::string(row.get_text(1)),
        "module": Json::string(row.get_text(2)),
        "message": Json::string(row.get_text(3)),
        "created_at": Json::number(row.get_int(4).to_double()),
      }),
    )
  }
  json_ok(Json::array(items))
}

///|
fn handle_plugins_list(app : ConsoleApp) -> Json {
  let rows = table_rows(
    app.db,
    "SELECT id, version, status FROM plugins ORDER BY id ASC",
  )
  let items : Array[Json] = []
  for row in rows {
    items.push(
      Json::object({
        "id": Json::string(row.get_text(0)),
        "version": Json::string(row.get_text(1)),
        "status": Json::string(row.get_text(2)),
      }),
    )
  }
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
  let rows = table_rows(
    app.db,
    "SELECT id, seq, role, content, tokens, created_at FROM messages WHERE session_id = '" +
    escaped +
    "' ORDER BY seq ASC LIMIT 200",
  )
  let items : Array[Json] = []
  for row in rows {
    items.push(
      Json::object({
        "id": Json::number(row.get_int(0).to_double()),
        "seq": Json::number(row.get_int(1).to_double()),
        "role": Json::string(row.get_text(2)),
        "content": Json::string(row.get_text(3)),
        "tokens": Json::number(row.get_int(4).to_double()),
        "created_at": Json::number(row.get_int(5).to_double()),
      }),
    )
  }
  json_ok(Json::array(items))
}

///|
/// 从 path 中取查询参数（如 `/api/x?query=a&limit=10`）。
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
      match rest.find("&") {
        Some(end) => rest[:end].to_owned()
        None => rest.to_owned()
      }
    }
    None => ""
  }
}

///|
fn handle_wizard_state(app : ConsoleApp) -> Json {
  let admins = count_table(app.db, "admin_users")
  let agents = count_table(app.db, "agents")
  json_ok(
    Json::object({
      "needs_admin": Json::boolean(admins == 0),
      "has_agent": Json::boolean(agents > 0),
      "step": Json::number(if admins == 0 { 1 } else { 2 }),
    }),
  )
}

///|
fn require_auth(app : ConsoleApp, cookie : String) -> Bool {
  match parse_cookie(cookie, "yanxin_session") {
    Some(token) => app.auth.verify_session(token) catch { _ => false }
    None => false
  }
}

///|
fn require_csrf(cookie : String, csrf : String) -> Bool {
  match parse_cookie(cookie, "yanxin_session") {
    Some(token) => csrf != "" && csrf == token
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
  if !require_auth(app, cookie) {
    return ApiResult::new(401, json_error("unauthorized"))
  }
  if method != "GET" && !require_csrf(cookie, csrf) {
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
    "logs_query" => ApiResult::new(200, handle_logs_query(app))
    "plugins_list" => ApiResult::new(200, handle_plugins_list(app))
    "providers_list" => ApiResult::new(200, json_ok(Json::array([])))
    "files_list" => ApiResult::new(200, json_ok(Json::array([])))
    "tasks_list" => ApiResult::new(200, handle_tasks_list(app))
    "sessions_list" => ApiResult::new(200, handle_sessions_list(app))
    "session_messages" =>
      ApiResult::new(200, handle_session_messages(app, query_param(path, "id")))
    "system_info" => ApiResult::new(200, handle_system_info(app))
    "wizard_state" => ApiResult::new(200, handle_wizard_state(app))
    "wizard_submit" => {
      let username = body_string(body, "username")
      let password = body_string(body, "password")
      guard username != "" && password != "" else {
        return ApiResult::new(400, json_error("missing_fields"))
      }
      app.auth.set_admin(username, password) catch {
        _ => return ApiResult::new(500, json_error("save_admin_failed"))
      }
      ApiResult::new(
        200,
        json_ok(Json::object({ "created": Json::boolean(true) })),
      )
    }
    "agents_create" => {
      let id = body_string(body, "id")
      let name = body_string(body, "name")
      let mode = body_string(body, "mode")
      guard id != "" && name != "" else {
        return ApiResult::new(400, json_error("missing_fields"))
      }
      let escaped_id = id.replace_all(old="'", new="''")
      let escaped_name = name.replace_all(old="'", new="''")
      app.db.exec(
        "INSERT OR REPLACE INTO agents (id, name, persona_dir, created_at, updated_at) VALUES ('" +
        escaped_id +
        "', '" +
        escaped_name +
        "', '" +
        (app.data_dir + "/agents/" + escaped_id) +
        "', " +
        @env.now().to_string() +
        ", " +
        @env.now().to_string() +
        ")",
      ) catch {
        _ => return ApiResult::new(500, json_error("save_agent_failed"))
      }
      ApiResult::new(200, json_ok(Json::object({ "id": Json::string(id) })))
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
