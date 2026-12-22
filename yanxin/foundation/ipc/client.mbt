///|
/// IPC 客户端：保存 socket 路径与当前连接，断线后可自动重连。
///
/// - `close()`：显式关闭，之后 `request` 会报错，直到调用 `reconnect()`；
/// - `disconnect()`：只断开当前连接，下次 `request` 自动重连（保留路径）；
/// - `reconnect()`：关闭旧连接并按原路径重新连接，`reconnect_count()` 计数；
/// - `request(..., auto_reconnect=true)`：写失败或读到连接关闭时自动重连并重试一次；
/// - `cancel(id)`：发送 `cancel` 请求取消一个在途请求（见 `protocol.mbt`）。
pub struct IpcClient {
  path : String
  mut conn : UdsConn?
  mut closed : Bool
  mut reconnects : Int32
}

///|
/// 连接一个 UDS IPC 服务端。
pub async fn IpcClient::connect(
  socket_path : String,
) -> IpcClient raise IpcError {
  let conn = UdsConn::connect(socket_path) catch {
    _ => raise ipc_error("IPC 连接失败：\{socket_path}")
  }
  { path: socket_path, conn: Some(conn), closed: false, reconnects: 0 }
}

///|
pub fn IpcClient::close(self : IpcClient) -> Unit {
  self.closed = true
  match self.conn {
    Some(conn) => {
      conn.close()
      self.conn = None
    }
    None => ()
  }
}

///|
/// 只断当前连接、不标记关闭；下次 `request` 会自动重连。
pub fn IpcClient::disconnect(self : IpcClient) -> Unit {
  match self.conn {
    Some(conn) => {
      conn.close()
      self.conn = None
    }
    None => ()
  }
}

///|
/// 当前是否有一条可用连接（未显式 close 且连接存在）。
pub fn IpcClient::is_connected(self : IpcClient) -> Bool {
  if self.closed {
    return false
  }
  match self.conn {
    Some(_) => true
    None => false
  }
}

///|
/// 重连次数（成功 reconnect 的次数，用于诊断）。
pub fn IpcClient::reconnect_count(self : IpcClient) -> Int32 {
  self.reconnects
}

///|
/// 关闭当前连接并按原路径重新连接。
pub async fn IpcClient::reconnect(self : IpcClient) -> Unit raise IpcError {
  match self.conn {
    Some(conn) => {
      conn.close()
      self.conn = None
    }
    None => ()
  }
  let conn = UdsConn::connect(self.path) catch {
    _ => raise ipc_error("IPC 重连失败：\{self.path}")
  }
  self.conn = Some(conn)
  self.closed = false
  self.reconnects = self.reconnects + 1
}

///|
fn IpcClient::drop_conn(self : IpcClient) -> Unit {
  match self.conn {
    Some(conn) => {
      conn.close()
      self.conn = None
    }
    None => ()
  }
}

///|
priv enum RpcRead {
  RpcValue(Json)
  RpcError(String)
  RpcClosed
}

///|
/// 发送一次请求并等待对应的响应；收到事件或其它请求的响应时跳过。
/// `timeout_ms` 到期抛 `IpcError("IPC 请求超时")`。
///
/// 连接失效（写失败 / 读到 EOF）时，`auto_reconnect=true` 会重连并重试一次；
/// 收到服务端的错误响应不会重试（请求可能已被处理）。
pub async fn IpcClient::request(
  self : IpcClient,
  id : Int32,
  method_name : String,
  params : Json,
  timeout_ms~ : Int32 = 5000,
  auto_reconnect~ : Bool = true,
) -> Json {
  let mut attempt = 0
  for ;; {
    if self.closed {
      raise ipc_error("IPC 连接已关闭：请先 reconnect")
    }
    match self.conn {
      Some(_) => ()
      None => {
        if !auto_reconnect {
          raise ipc_error("IPC 未连接")
        }
        self.reconnect() catch { _ => raise ipc_error("IPC 重连失败") }
      }
    }
    let conn = match self.conn {
      Some(conn) => conn
      None => raise ipc_error("IPC 未连接")
    }
    let wrote = try {
      conn.write(@utf8.encode(encode_request(id, method_name, params) + "\n"))
      true
    } catch {
      _ => false
    }
    if !wrote {
      self.drop_conn()
      attempt = attempt + 1
      if !auto_reconnect || attempt >= 2 {
        raise ipc_error("IPC 写入失败")
      }
      continue
    }
    let outcome : RpcRead? = @async.with_timeout_opt(timeout_ms, () => {
      for ;; {
        let line = conn.read_until("\n") catch { _ => return RpcRead::RpcClosed }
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
                  return RpcRead::RpcError(error)
                }
                return RpcRead::RpcValue(result)
              }
              _ => continue
            }
          }
          None => return RpcRead::RpcClosed
        }
      }
      RpcRead::RpcClosed
    })
    match outcome {
      Some(RpcRead::RpcValue(value)) => return value
      Some(RpcRead::RpcError(message)) => raise ipc_error(message)
      Some(RpcRead::RpcClosed) => {
        self.drop_conn()
        attempt = attempt + 1
        if !auto_reconnect || attempt >= 2 {
          raise ipc_error("IPC 连接已关闭")
        }
      }
      None => raise ipc_error("IPC 请求超时")
    }
  }
  raise ipc_error("IPC 请求失败")
}

///|
/// 读取一条事件（跳过响应）；超时返回 None。
pub async fn IpcClient::next_event(
  self : IpcClient,
  timeout_ms~ : Int32 = 5000,
) -> (String, Json)? {
  if self.closed {
    raise ipc_error("IPC 连接已关闭")
  }
  match self.conn {
    Some(_) => ()
    None => self.reconnect() catch { _ => raise ipc_error("IPC 重连失败") }
  }
  let conn = match self.conn {
    Some(conn) => conn
    None => raise ipc_error("IPC 未连接")
  }
  let outcome = @async.with_timeout_opt(timeout_ms, () => {
    for ;; {
      let line = conn.read_until("\n") catch {
        _ => return None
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
        None => return None
      }
    }
    None
  })
  match outcome {
    Some(value) => value
    None => None
  }
}

///|
/// 取消一个在途请求（按请求 id）。发送 `cancel` 方法后立即返回，不等待响应；
/// 服务端会为被取消的请求回一条 `error="request cancelled"` 的响应。
pub async fn IpcClient::cancel(
  self : IpcClient,
  id : Int32,
) -> Unit raise IpcError {
  let conn = match self.conn {
    Some(conn) => conn
    None => raise ipc_error("IPC 未连接，无法取消")
  }
  let payload = encode_request(
    0,
    CANCEL_METHOD,
    Json::object({ "id": Json::number(id.to_double()) }),
  ) + "\n"
  conn.write(@utf8.encode(payload)) catch {
    _ => raise ipc_error("IPC 取消请求发送失败")
  }
}
