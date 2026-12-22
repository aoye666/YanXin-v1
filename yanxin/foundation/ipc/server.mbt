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
  queue_limit : Int32
  audit : @audit.AuditLog?
}

///|
/// 启动 UDS IPC 服务，监听 `socket_path`。
///
/// 与 TCP 的差异：UDS 不会自动清理上次异常退出留下的 socket 文件，
/// 这里由 `UdsServer::bind` 负责先删除再绑定。
/// `queue_limit` 是每连接待处理请求队列上限（默认 1000，spec Decisions 5）；
/// `audit_path` 非空时，队列溢出等背压事件写进该审计日志。
pub fn IpcServer::start(
  socket_path : String,
  queue_limit~ : Int32 = MAX_QUEUE_LENGTH,
  audit_path~ : String = "",
) -> IpcServer raise IpcError {
  let server = UdsServer::bind(socket_path) catch {
    _ => raise ipc_error("IPC 监听失败：\{socket_path}")
  }
  let limit = if queue_limit < 1 { 1 } else { queue_limit }
  let audit = if audit_path == "" {
    None
  } else {
    Some(@audit.AuditLog::new(audit_path))
  }
  { server, conns: [], queue_limit: limit, audit, }
}

///|
/// 监听路径（用于日志、doctor 与客户端连接）。
pub fn IpcServer::socket_path(self : IpcServer) -> String {
  self.server.path()
}

///|
/// 每连接队列上限。
pub fn IpcServer::queue_limit(self : IpcServer) -> Int32 {
  self.queue_limit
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
) -> Unit noraise {
  let line = @utf8.encode(encode_event(event, data) + "\n")
  for item in self.conns {
    item.conn.write(line) catch {
      _ => ()
    }
  }
}

///|
/// 串行化同一连接上的写入（读循环的回压错误与工作循环的响应会并发写）。
async fn ipc_write_line(
  conn : UdsConn,
  write_lock : @async.Mutex,
  line : String,
) -> Unit noraise {
  write_lock.acquire()
  defer write_lock.release()
  conn.write(@utf8.encode(line)) catch { _ => () }
}

///|
fn ipc_request_id(line : String) -> Int32 {
  match decode(line) {
    Some(Message::Request(id~, ..)) => id
    _ => 0
  }
}

///|
/// 队列溢出时写审计（spec Decisions 5：超过上限直接报错并记录审计）。
async fn ipc_audit_queue_full(
  audit : @audit.AuditLog?,
  socket_path : String,
  id : Int32,
  queue_limit : Int32,
) -> Unit noraise {
  match audit {
    Some(log) => {
      let event = Json::object({
        "event": Json::string("ipc.queue_full"),
        "socket": Json::string(socket_path),
        "request_id": Json::number(id.to_double()),
        "queue_limit": Json::number(queue_limit.to_double()),
      })
      log.append(event) catch { _ => () }
    }
    None => ()
  }
}

///|
/// 读循环：持续读行并投递到有界队列；队列满时给该请求回 `IPC queue full`
/// 并写审计（显式背压，不阻塞读也不丢消息）。
async fn ipc_read_loop(
  conn : UdsConn,
  queue : @aqueue.Queue[String],
  write_lock : @async.Mutex,
  pending : Map[Int32, @async.Task[Unit]],
  audit : @audit.AuditLog?,
  socket_path : String,
  queue_limit : Int32,
) -> Unit noraise {
  for ;; {
    let line = conn.read_until("\n") catch { _ => break }
    match line {
      Some(text) => {
        let trimmed : String = text.trim().to_owned()
        if trimmed == "" {
          continue
        }
        if !within_limit(trimmed) {
          ipc_write_line(
            conn,
            write_lock,
            encode_response(0, Json::null(), error="message too large") + "\n",
          )
          break
        }
        // cancel 在读循环里直接处理：工作循环可能正 await 一个慢请求，
        // 只有读循环保持空闲才能及时取消它。
        match decode(trimmed) {
          Some(Message::Request(id~, method_name~, params~)) if method_name == CANCEL_METHOD => {
            ipc_handle_cancel(conn, write_lock, pending, id, params)
            continue
          }
          _ => ()
        }
        let pushed = queue.try_put(trimmed) catch { _ => false }
        if !pushed {
          let id = ipc_request_id(trimmed)
          ipc_write_line(
            conn,
            write_lock,
            encode_response(id, Json::null(), error="IPC queue full") + "\n",
          )
          ipc_audit_queue_full(audit, socket_path, id, queue_limit)
        }
      }
      None => break
    }
  }
  queue.close()
}

///|
fn ipc_cancel_target(params : Json) -> Int32? {
  match params {
    Object(map) =>
      match map.get("id") {
        Some(Number(value, ..)) => Some(value.to_int())
        _ => None
      }
    _ => None
  }
}

///|
/// 处理一条 `cancel` 请求：取消对应在途 task，给被取消的请求回
/// `error="request cancelled"`，并给 cancel 请求本身回 `{"cancelled": bool}`。
async fn ipc_handle_cancel(
  conn : UdsConn,
  write_lock : @async.Mutex,
  pending : Map[Int32, @async.Task[Unit]],
  id : Int32,
  params : Json,
) -> Unit noraise {
  let cancelled = match ipc_cancel_target(params) {
    Some(target_id) =>
      match pending.get(target_id) {
        Some(task) => {
          let finished = try {
            match task.try_wait() {
              Some(_) => true
              None => false
            }
          } catch {
            _ => true
          }
          if finished {
            pending.remove(target_id)
            false
          } else {
            task.cancel()
            pending.remove(target_id)
            ipc_write_line(
              conn,
              write_lock,
              encode_response(
                target_id,
                Json::null(),
                error="request cancelled",
              ) + "\n",
            )
            true
          }
        }
        None => false
      }
    None => false
  }
  ipc_write_line(
    conn,
    write_lock,
    encode_response(
      id,
      Json::object({ "cancelled": Json::boolean(cancelled) }),
    ) + "\n",
  )
}

///|
/// 单连接处理核心：读循环投放 → 工作循环串行执行（每个请求一个可取消 task）→
/// 读循环里直接处理 `cancel` 方法，取消对应在途 task。
///
/// 队列上限由 `queue_limit` 控制；超过时由读循环回错误（见 `ipc_read_loop`）。
async fn ipc_serve_connection(
  conn : UdsConn,
  handler : async (String, Json) -> Json noraise,
  queue_limit : Int32,
  audit : @audit.AuditLog?,
  socket_path : String,
) -> Unit {
  let queue : @aqueue.Queue[String] = @aqueue.Queue::Queue(
    kind=@aqueue.Kind::Blocking(queue_limit),
  )
  let write_lock = @async.Mutex::Mutex()
  let pending : Map[Int32, @async.Task[Unit]] = Map([])
  @async.with_task_group(group => {
    let reader = group.spawn(() => {
      ipc_read_loop(
        conn,
        queue,
        write_lock,
        pending,
        audit,
        socket_path,
        queue_limit,
      )
    })
    for ;; {
      let line = queue.get() catch { _ => break }
      let trimmed = line.trim()
      if trimmed == "" {
        continue
      }
      match decode(trimmed) {
        Some(Message::Request(id~, method_name~, params~)) => {
          if method_name == CANCEL_METHOD {
            ipc_handle_cancel(conn, write_lock, pending, id, params)
          } else {
            let task = group.spawn(() => {
              let outcome = @async.handle_cancellation(async fn() {
                handler(method_name, params)
              })
              match outcome {
                Some(result) =>
                  ipc_write_line(
                    conn,
                    write_lock,
                    encode_response(id, result) + "\n",
                  )
                None => ()
              }
              pending.remove(id)
            })
            pending[id] = task
            let _ = try {
              task.wait()
            } catch {
              _ => ()
            }
            pending.remove(id)
          }
        }
        Some(Message::Event(..)) => ()
        Some(Message::Response(..)) => ()
        None =>
          ipc_write_line(
            conn,
            write_lock,
            encode_response(0, Json::null(), error="invalid message") + "\n",
          )
      }
    }
    queue.close()
    reader.cancel()
    for _, task in pending {
      task.cancel()
    }
  })
}

///|
/// 接受一个连接并逐行处理请求（同步 handler），直到客户端断开。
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
  ipc_serve_connection(
    conn,
    fn(method_name, params) { handler(method_name, params) },
    self.queue_limit,
    self.audit,
    self.socket_path(),
  ) catch {
    _ => ()
  }
}

///|
/// 接受一个连接并逐行处理请求（async handler，可被 `cancel` 取消），直到客户端断开。
pub async fn IpcServer::serve_once_async(
  self : IpcServer,
  handler : async (String, Json) -> Json noraise,
) -> Unit raise IpcError {
  let conn = self.server.accept() catch {
    _ => raise ipc_error("IPC accept 失败")
  }
  let item : IpcConn = { conn, }
  self.conns.push(item)
  defer conn.close()
  ipc_serve_connection(
    conn,
    handler,
    self.queue_limit,
    self.audit,
    self.socket_path(),
  ) catch {
    _ => ()
  }
}

///|
/// 持续接受连接（同步 handler）。
pub async fn IpcServer::serve_forever(
  self : IpcServer,
  handler : (String, Json) -> Json,
) -> Unit raise IpcError {
  for ;; {
    self.serve_once(handler)
  }
}

///|
/// 持续接受连接（async handler，可取消）。
pub async fn IpcServer::serve_forever_async(
  self : IpcServer,
  handler : async (String, Json) -> Json noraise,
) -> Unit raise IpcError {
  for ;; {
    self.serve_once_async(handler)
  }
}
