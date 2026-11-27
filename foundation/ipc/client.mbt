///|
pub struct IpcClient {
  conn : UdsConn
}

///|
/// 连接一个 UDS IPC 服务端。
pub async fn IpcClient::connect(
  socket_path : String,
) -> IpcClient raise IpcError {
  let conn = UdsConn::connect(socket_path) catch {
    _ => raise ipc_error("IPC 连接失败：\{socket_path}")
  }
  { conn, }
}

///|
pub fn IpcClient::close(self : IpcClient) -> Unit {
  self.conn.close()
}

///|
/// 发送一次请求并等待对应的响应；收到事件时跳过。
/// `timeout_ms` 到期抛 `IpcError("IPC 请求超时")`。
pub async fn IpcClient::request(
  self : IpcClient,
  id : Int32,
  method_name : String,
  params : Json,
  timeout_ms~ : Int32 = 5000,
) -> Json {
  self.conn.write(@utf8.encode(encode_request(id, method_name, params) + "\n")) catch {
    _ => raise ipc_error("IPC 写入失败")
  }
  let outcome = @async.with_timeout_opt(timeout_ms, () => {
    for ;; {
      let line = self.conn.read_until("\n") catch {
        _ => raise ipc_error("IPC 读取失败")
      }
      match line {
        Some(text) => {
          let trimmed = text.trim()
          if trimmed == "" {
            continue
          }
          match decode(trimmed) {
            Some(Message::Response(id=response_id, result~, error~)) => {
              if response_id != id {
                continue
              }
              if error != "" {
                raise ipc_error(error)
              }
              return Some(result)
            }
            _ => continue
          }
        }
        None => raise ipc_error("IPC 连接已关闭")
      }
    }
    None
  })
  match outcome {
    Some(Some(value)) => value
    _ => raise ipc_error("IPC 请求超时")
  }
}

///|
/// 读取一条事件（跳过响应）；超时返回 None。
pub async fn IpcClient::next_event(
  self : IpcClient,
  timeout_ms~ : Int32 = 5000,
) -> (String, Json)? {
  let outcome = @async.with_timeout_opt(timeout_ms, () => {
    for ;; {
      let line = self.conn.read_until("\n") catch {
        _ => raise ipc_error("IPC 读取失败")
      }
      match line {
        Some(text) => {
          let trimmed = text.trim()
          if trimmed == "" {
            continue
          }
          match decode(trimmed) {
            Some(Message::Event(event~, data~)) => return Some((event, data))
            _ => continue
          }
        }
        None => raise ipc_error("IPC 连接已关闭")
      }
    }
    None
  })
  match outcome {
    Some(value) => value
    None => None
  }
}
