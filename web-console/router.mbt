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
    Route::new("GET", "/api/accounts", "accounts_list"),
    Route::new("POST", "/api/accounts", "accounts_save"),
    Route::new("GET", "/api/jobs", "jobs_list"),
    Route::new("POST", "/api/jobs", "jobs_save"),
    Route::new("GET", "/api/memories", "memories_search"),
    Route::new("GET", "/api/logs", "logs_query"),
    Route::new("GET", "/api/plugins", "plugins_list"),
    Route::new("GET", "/api/providers", "providers_list"),
    Route::new("GET", "/api/files", "files_list"),
    Route::new("GET", "/api/tasks", "tasks_list"),
    Route::new("GET", "/api/sessions", "sessions_list"),
    Route::new("GET", "/api/sessions/messages", "session_messages"),
    Route::new("POST", "/api/chat/send", "chat_send"),
    Route::new("GET", "/api/system", "system_info"),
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
pub fn security_headers() -> Map[String, String] {
  Map([
    ("Content-Type", "application/json; charset=utf-8"),
    ("X-Content-Type-Options", "nosniff"),
    ("X-Frame-Options", "DENY"),
    ("Referrer-Policy", "no-referrer"),
    (
      "Content-Security-Policy", "default-src 'self'; script-src 'self'; style-src 'self' 'unsafe-inline'; img-src 'self' data:; frame-ancestors 'none'",
    ),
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
