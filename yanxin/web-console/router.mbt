///|
/// 一条控制台路由。
pub struct Route {
  method : String
  path : String
  name : String
}

///|
pub fn Route::new(method : String, path : String, name : String) -> Route {
  { method, path, name, }
}

///|
/// 全部 API 路由表（顺序即匹配优先级）。
pub fn routes() -> Array[Route] {
  [
    Route::new("POST", "/api/login", "login"),
    Route::new("POST", "/api/logout", "logout"),
    Route::new("GET", "/api/overview", "overview"),
    Route::new("GET", "/api/agents", "agents_list"),
    Route::new("POST", "/api/agents", "agents_create"),
    Route::new("GET", "/api/agents/persona", "persona_read"),
    Route::new("POST", "/api/agents/persona", "persona_write"),
    Route::new("POST", "/api/agents/update", "agents_update"),
    Route::new("POST", "/api/agents/delete", "agents_delete"),
    Route::new("GET", "/api/accounts", "accounts_list"),
    Route::new("POST", "/api/accounts", "accounts_save"),
    Route::new("GET", "/api/jobs", "jobs_list"),
    Route::new("POST", "/api/jobs", "jobs_save"),
    Route::new("GET", "/api/memories", "memories_search"),
    Route::new("POST", "/api/memories", "memories_create"),
    Route::new("PATCH", "/api/memories", "memories_update"),
    Route::new("DELETE", "/api/memories", "memories_delete"),
    Route::new("GET", "/api/memories/trace", "memories_trace"),
    Route::new("GET", "/api/memories/imports", "memories_imports"),
    Route::new("POST", "/api/memories/rollback", "memories_rollback"),
    Route::new("GET", "/api/logs", "logs_query"),
    Route::new("GET", "/api/plugins", "plugins_list"),
    Route::new("POST", "/api/plugins", "plugins_install"),
    Route::new("PATCH", "/api/plugins", "plugins_update"),
    Route::new("GET", "/api/mcp", "mcp_list"),
    Route::new("POST", "/api/mcp", "mcp_save"),
    Route::new("POST", "/api/mcp/delete", "mcp_delete"),
    Route::new("POST", "/api/mcp/test", "mcp_test"),
    Route::new("GET", "/api/a2a", "a2a_list"),
    Route::new("POST", "/api/a2a", "a2a_save"),
    Route::new("POST", "/api/a2a/delete", "a2a_delete"),
    Route::new("POST", "/api/a2a/test", "a2a_test"),
    Route::new("GET", "/api/a2a/token", "a2a_token"),
    Route::new("GET", "/api/models", "models_list"),
    Route::new("GET", "/api/providers", "providers_list"),
    Route::new("POST", "/api/providers", "providers_save"),
    Route::new("DELETE", "/api/providers", "providers_delete"),
    Route::new("POST", "/api/providers/discover", "providers_discover"),
    Route::new("GET", "/api/files", "files_list"),
    Route::new("GET", "/api/files/read", "files_read"),
    Route::new("POST", "/api/files/write", "files_write"),
    Route::new("POST", "/api/files/mkdir", "files_mkdir"),
    Route::new("POST", "/api/files/delete", "files_delete"),
    Route::new("POST", "/api/tasks", "tasks_create"),
    Route::new("POST", "/api/tasks/cancel", "tasks_cancel"),
    Route::new("POST", "/api/tasks/resume", "tasks_resume"),
    Route::new("GET", "/api/tasks", "tasks_list"),
    Route::new("GET", "/api/tasks/artifacts", "tasks_artifacts"),
    Route::new("GET", "/api/sessions", "sessions_list"),
    Route::new("GET", "/api/sessions/messages", "session_messages"),
    Route::new("POST", "/api/chat/send", "chat_send"),
    Route::new("GET", "/api/system", "system_info"),
    Route::new("GET", "/api/settings", "settings_get"),
    Route::new("POST", "/api/settings", "settings_save"),
    Route::new("GET", "/api/security", "security_get"),
    Route::new("POST", "/api/security", "security_save"),
    Route::new("GET", "/api/backups", "backups_list"),
    Route::new("POST", "/api/backups", "backups_create"),
    Route::new("POST", "/api/backups/restore", "backups_restore"),
    Route::new("GET", "/api/plugin-pages", "plugin_pages_list"),
    Route::new("POST", "/api/attachments", "attachments_upload"),
    Route::new("GET", "/api/attachments/read", "attachments_read"),
    Route::new("GET", "/api/memories/options", "memories_options"),
    Route::new("GET", "/api/wizard", "wizard_state"),
    Route::new("POST", "/api/wizard", "wizard_submit"),
  ]
}

///|
/// 匹配路由；返回 route name。
pub fn match_route(method : String, path : String) -> String? {
  let clean_path = match path.find("?") {
    Some(index) => path[:index].to_owned()
    None => path
  }
  for route in routes() {
    if route.method == method && route.path == clean_path {
      return Some(route.name)
    }
  }
  // 前缀匹配（如 /api/files/xxx 归 files_list）
  for route in routes() {
    if route.method == method && clean_path.has_prefix(route.path + "/") {
      return Some(route.name)
    }
  }
  None
}

///|
/// 统一安全响应头。
/// `nonce` 非空时 CSP 允许带该 nonce 的内联脚本（W11）；
/// `plugin_frame` 为插件 iframe 文档例外：允许同源嵌套，其余仍 DENY。
pub fn security_headers(
  nonce~ : String = "",
  plugin_frame~ : Bool = false,
) -> Map[String, String] {
  let script_src = if nonce != "" {
    "'self' 'nonce-" + nonce + "'"
  } else {
    "'self'"
  }
  let frame_options = if plugin_frame { "SAMEORIGIN" } else { "DENY" }
  let frame_ancestors = if plugin_frame { "'self'" } else { "'none'" }
  let csp = "default-src 'self'; script-src " +
    script_src +
    "; style-src 'self' 'unsafe-inline'; img-src 'self' data:; frame-src 'self'; frame-ancestors " +
    frame_ancestors
  Map([
    ("Content-Type", "application/json; charset=utf-8"),
    ("X-Content-Type-Options", "nosniff"),
    ("X-Frame-Options", frame_options),
    ("Referrer-Policy", "no-referrer"),
    ("Content-Security-Policy", csp),
  ])
}

///|
/// 统一 JSON 响应：`{ok, data?, error?}`。
pub fn json_ok(data : Json) -> Json {
  Json::object({ "ok": Json::boolean(true), "data": data })
}

///|
pub fn json_error(message : String) -> Json {
  Json::object({ "ok": Json::boolean(false), "error": Json::string(message) })
}
