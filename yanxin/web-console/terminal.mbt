///|
/// 终端会话桥：WebSocket 层的纯逻辑部分（创建 / 写 / 读 / 关闭）。
///
/// 真实 PTY 用 `foundation/process` 的 `PtySession`；WebSocket 收发在 server 层。
pub struct TerminalBridge {
  sessions : Map[String, @process.PtySession]
  mut next_id : Int32
}

///|
pub fn TerminalBridge::new() -> TerminalBridge {
  { sessions: Map([]), next_id: 1, }
}

///|
pub async fn TerminalBridge::spawn(
  self : TerminalBridge,
  cmd~ : String = "bash",
) -> Json raise ConsoleError {
  let session = @process.PtySession::spawn(cmd) catch {
    _ => raise console_error("启动 PTY 失败")
  }
  let id = "term-" + self.next_id.to_string()
  self.next_id = self.next_id + 1
  self.sessions[id] = session
  Json::object({
    "id": Json::string(id),
    "pid": Json::number(session.pid().to_double()),
  })
}

///|
pub async fn TerminalBridge::write(
  self : TerminalBridge,
  id : String,
  data : String,
) -> Unit raise ConsoleError {
  let session = match self.sessions.get(id) {
    Some(value) => value
    None => raise console_error("终端会话不存在：\{id}")
  }
  session.write(@utf8.encode(data)) catch {
    _ => raise console_error("写入终端失败")
  }
}

///|
pub async fn TerminalBridge::read(
  self : TerminalBridge,
  id : String,
) -> String raise ConsoleError {
  let session = match self.sessions.get(id) {
    Some(value) => value
    None => raise console_error("终端会话不存在：\{id}")
  }
  let chunk = session.read_some() catch { _ => None }
  match chunk {
    Some(data) => @utf8.decode(data) catch { _ => "" }
    None => ""
  }
}

///|
pub fn TerminalBridge::close(self : TerminalBridge, id : String) -> Unit {
  match self.sessions.get(id) {
    Some(session) => {
      session.kill()
      session.close()
      self.sessions.remove(id)
    }
    None => ()
  }
}

///|
pub fn TerminalBridge::count(self : TerminalBridge) -> Int32 {
  self.sessions.length()
}
