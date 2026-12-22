///|
/// PTY 终端会话管理器（**危险**，必须过审批门）。
///
/// 每个会话一个 `PtySession`；`terminal_spawn` / `terminal_write` /
/// `terminal_read` / `terminal_kill` 四个工具。都接受 `timeout_ms`（默认 30s）。
pub struct TerminalManager {
  sessions : Map[String, @process.PtySession]
  mut next_id : Int32
}

///|
pub fn TerminalManager::new() -> TerminalManager {
  { sessions: Map([]), next_id: 1, }
}

///|
pub fn TerminalManager::count(self : TerminalManager) -> Int32 {
  self.sessions.length()
}

///|
/// 注册终端工具。
pub fn register_terminal_tools(
  registry : ToolRegistry,
  manager : TerminalManager,
) -> Unit {
  registry.upsert(
    Tool::new(
      "terminal_spawn",
      "启动一个 PTY 交互式 shell（危险）",
      Dangerous,
      async fn(args) {
        let cmd = arg_string(args, "cmd", default="bash")
        let timeout_ms = arg_timeout_ms(args)
        let outcome : Json? = @async.with_timeout_opt(timeout_ms, () => {
          let session = @process.PtySession::spawn(cmd) catch {
            _ => return err_result("启动终端失败：\{cmd}")
          }
          let id = "term-" + manager.next_id.to_string()
          manager.next_id = manager.next_id + 1
          manager.sessions[id] = session
          ok_result(
            Json::object({
              "id": Json::string(id),
              "pid": Json::number(session.pid().to_double()),
            }),
          )
        }) catch {
          _ => None
        }
        match outcome {
          Some(result) => result
          None => raise tool_error("启动终端超时（\{timeout_ms}ms）：\{cmd}")
        }
      },
      parameters="{\"type\":\"object\",\"properties\":{\"cmd\":{\"type\":\"string\"},\"timeout_ms\":{\"type\":\"integer\"}}}",
    ),
  )
  registry.upsert(
    Tool::new(
      "terminal_write",
      "向 PTY 会话写入（危险）",
      Dangerous,
      async fn(args) {
        let id = arg_string(args, "id")
        let data = arg_string(args, "data")
        let session = match manager.sessions.get(id) {
          Some(value) => value
          None => raise tool_error("终端会话不存在：\{id}")
        }
        let timeout_ms = arg_timeout_ms(args)
        let outcome : Json? = @async.with_timeout_opt(timeout_ms, () => {
          session.write(@utf8.encode(data)) catch {
            _ => return err_result("写入终端失败：\{id}")
          }
          ok_result(Json::boolean(true))
        }) catch {
          _ => None
        }
        match outcome {
          Some(result) => result
          None => raise tool_error("写入终端超时（\{timeout_ms}ms）：\{id}")
        }
      },
      parameters="{\"type\":\"object\",\"properties\":{\"id\":{\"type\":\"string\"},\"data\":{\"type\":\"string\"},\"timeout_ms\":{\"type\":\"integer\"}},\"required\":[\"id\",\"data\"]}",
    ),
  )
  registry.upsert(
    Tool::new(
      "terminal_read",
      "读 PTY 会话输出（最多 4KB）",
      Read,
      async fn(args) {
        let id = arg_string(args, "id")
        let session = match manager.sessions.get(id) {
          Some(value) => value
          None => raise tool_error("终端会话不存在：\{id}")
        }
        let timeout_ms = arg_timeout_ms(args)
        let outcome : Json? = @async.with_timeout_opt(timeout_ms, () => {
          let chunk = session.read_some() catch { _ => None }
          match chunk {
            Some(data) => ok_result(Json::string(@utf8.decode(data)))
            None => ok_result(Json::string(""))
          }
        }) catch {
          _ => None
        }
        match outcome {
          Some(result) => result
          None => raise tool_error("读取终端超时（\{timeout_ms}ms）：\{id}")
        }
      },
      parameters="{\"type\":\"object\",\"properties\":{\"id\":{\"type\":\"string\"},\"timeout_ms\":{\"type\":\"integer\"}},\"required\":[\"id\"]}",
    ),
  )
  registry.upsert(
    Tool::new(
      "terminal_kill",
      "终止 PTY 会话（危险）",
      Dangerous,
      async fn(args) {
        let id = arg_string(args, "id")
        let session = match manager.sessions.get(id) {
          Some(value) => value
          None => raise tool_error("终端会话不存在：\{id}")
        }
        let timeout_ms = arg_timeout_ms(args)
        let outcome : Json? = @async.with_timeout_opt(timeout_ms, () => {
          session.kill()
          ignore(session.wait() catch { _ => -1 })
          session.close()
          manager.sessions.remove(id)
          ok_result(Json::boolean(true))
        }) catch {
          _ => None
        }
        match outcome {
          Some(result) => result
          None => raise tool_error("终止终端超时（\{timeout_ms}ms）：\{id}")
        }
      },
      parameters="{\"type\":\"object\",\"properties\":{\"id\":{\"type\":\"string\"},\"timeout_ms\":{\"type\":\"integer\"}},\"required\":[\"id\"]}",
    ),
  )
}
