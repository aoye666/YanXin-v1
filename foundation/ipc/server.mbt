///|
pub(all) suberror IpcError {
  IpcError(message~ : String)
}

///|
pub fn ipc_error(message : String) -> IpcError {
  IpcError::IpcError(message~)
}

///|
/// 一条已建立的客户端连接（服务端视角）。
pub struct IpcConn {
  conn : UdsConn
}

///|
/// 本地 Unix domain socket IPC 服务。连接列表用于事件广播。
pub struct IpcServer {
  server : UdsServer
  conns : Array[IpcConn]
}

///|
/// 启动 UDS IPC 服务，监听 `socket_path`。
///
/// 与 TCP 的差异：UDS 不会自动清理上次异常退出留下的 socket 文件，
/// 这里由 `UdsServer::bind` 负责先删除再绑定。
pub fn IpcServer::start(socket_path : String) -> IpcServer raise IpcError {
  let server = UdsServer::bind(socket_path) catch {
    _ => raise ipc_error("IPC 监听失败：\{socket_path}")
  }
  { server, conns: [], }
}

///|
/// 监听路径（用于日志、doctor 与客户端连接）。
pub fn IpcServer::socket_path(self : IpcServer) -> String {
  self.server.path()
}

///|
pub fn IpcServer::close(self : IpcServer) -> Unit {
  for item in self.conns {
    item.conn.close()
  }
  self.conns.clear()
  self.server.close()
}

///|
pub fn IpcServer::connection_count(self : IpcServer) -> Int32 {
  self.conns.length()
}

///|
/// 向所有已连接客户端推送一条事件；写失败的连接会被移除。
pub async fn IpcServer::broadcast(
  self : IpcServer,
  event : String,
  data : Json,
) -> Unit {
  let line = @utf8.encode(encode_event(event, data) + "\n")
  for item in self.conns {
    item.conn.write(line) catch {
      _ => ()
    }
  }
}

///|
/// 接受一个连接并逐行处理请求，直到客户端断开。
pub async fn IpcServer::serve_once(
  self : IpcServer,
  handler : (String, Json) -> Json,
) -> Unit raise IpcError {
  let conn = self.server.accept() catch {
    _ => raise ipc_error("IPC accept 失败")
  }
  let item : IpcConn = { conn, }
  self.conns.push(item)
  defer conn.close()
  for ;; {
    let line = conn.read_until("\n") catch { _ => break }
    match line {
      Some(text) => {
        let trimmed = text.trim()
        if trimmed == "" {
          continue
        }
        if !within_limit(trimmed) {
          conn.write(
            @utf8.encode(
              encode_response(0, Json::null(), error="message too large") + "\n",
            ),
          ) catch {
            _ => break
          }
          break
        }
        match decode(trimmed) {
          Some(Message::Request(id~, method_name~, params~)) => {
            let result = handler(method_name, params)
            conn.write(@utf8.encode(encode_response(id, result) + "\n")) catch {
              _ => break
            }
          }
          Some(Message::Event(..)) => ()
          Some(Message::Response(..)) => ()
          None =>
            conn.write(
              @utf8.encode(
                encode_response(0, Json::null(), error="invalid message") + "\n",
              ),
            ) catch {
              _ => break
            }
        }
      }
      None => break
    }
  }
}

///|
/// 持续接受连接。
pub async fn IpcServer::serve_forever(
  self : IpcServer,
  handler : (String, Json) -> Json,
) -> Unit raise IpcError {
  for ;; {
    self.serve_once(handler)
  }
}
