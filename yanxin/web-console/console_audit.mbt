///|
/// 控制台写操作的审计落盘。
///
/// 所有 `POST / PATCH / DELETE` 的 `/api` 调用（包括登录失败）都记一条
/// `console.write` 事件：动作名、方法、路径、状态、操作对象、来源 IP。
/// 只写元信息，不写请求体里的密码 / API Key / 配置内容。

///|
/// 同一审计日志文件共用的追加锁。
///
/// `AuditLog::append` 是「读尾部哈希 → 追加一行」的 read-modify-write，
/// 并发请求会交错写出断链；按路径串行化。
let console_audit_locks : Map[String, @async.Mutex] = Map([])

///|
fn console_audit_lock(path : String) -> @async.Mutex {
  match console_audit_locks.get(path) {
    Some(lock) => lock
    None => {
      let lock = @async.Mutex::Mutex()
      console_audit_locks[path] = lock
      lock
    }
  }
}

///|
/// 去掉查询串，避免把搜索词之类写进审计路径。
fn audit_clean_path(path : String) -> String {
  match path.find("?") {
    Some(index) => path[:index].to_owned()
    None => path
  }
}

///|
/// 从请求体取一个标识字段（字符串或数字）。
fn audit_ident(body : Json, key : String) -> String {
  match body {
    Object(map) =>
      match map.get(key) {
        Some(String(text)) => text
        Some(Number(value, ..)) => value.to_int64().to_string()
        _ => ""
      }
    _ => ""
  }
}

///|
/// 一次写操作的主要对象：按 id / 名称 / 用户名等顺序取第一个非空值。
fn audit_target(body : Json) -> String {
  for key in [
    "id", "plugin_id", "name", "agent_id", "file", "path", "step", "username",
  ] {
    let value = audit_ident(body, key)
    if value != "" {
      return value
    }
  }
  ""
}

///|
/// 把一次 API 写调用转成审计事件。只含元信息，绝不能带请求体里的密钥。
fn console_audit_event(
  method : String,
  path : String,
  body : Json,
  status : Int32,
  ip : String,
) -> Json {
  let action = match match_route(method, path) {
    Some(name) => name
    None => "unknown"
  }
  Json::object({
    "event": Json::string("console.write"),
    "action": Json::string(action),
    "method": Json::string(method),
    "path": Json::string(audit_clean_path(path)),
    "status": Json::number(status.to_double()),
    "ok": Json::boolean(status >= 200 && status < 300),
    "target": Json::string(audit_target(body)),
    "ip": Json::string(ip),
    "at_ms": Json::number(@env.now().to_double()),
  })
}

///|
/// 追加一条控制台审计事件；审计是旁路证据链，失败不影响 API 的结果。
pub async fn append_console_audit(
  app : ConsoleApp,
  event : Json,
) -> Unit noraise {
  guard app.data_dir != "" else { return }
  let log = @audit.AuditLog::new(app.data_dir + "/audit.jsonl")
  let lock = console_audit_lock(log.path())
  lock.acquire()
  defer lock.release()
  @audit.AuditLog::append(log, event) catch {
    _ => ()
  }
}
