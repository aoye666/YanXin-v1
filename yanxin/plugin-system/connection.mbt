///|
/// 与插件之间的多路复用连接。
///
/// 一条 UDS 上两个方向同时有请求：
///
/// - 核心 → 插件（`plugin/*`、`tool/*`、`event/dispatch`）：id 从 1 起，
///   永远小于 `PLUGIN_ID_BASE`；
/// - 插件 → 核心（`host/*`）：id 从 `PLUGIN_ID_BASE` 起。
///
/// `foundation/ipc` 的 `IpcClient::request` 只认自己 id 的 Response，插件发来的
/// Request 会被读循环直接 `continue` 丢掉，Response 也没有按 id 路由给等待方。
/// 所以这里在 `UdsConn` 上自己做读循环：
///
/// - Response（id 在核心段）→ 投递给等待方；id 在插件段的 Response 是插件自己
///   请求的回包，核心不管；
/// - Request → 交给 `host.mbt` 处理（按到达顺序排队），处理完写回同 id 的 Response；
/// - Event（插件 → 核心）→ 第一版不处理。
///
/// 写方向用一把锁串行化，避免两个任务各写半帧。

///|
/// 插件自用 id 的起点。核心的请求 id 永远小于它。
pub const PLUGIN_ID_BASE : Int32 = 1_000_001

///|
/// 一次请求的结局（读循环投递给等待方）。
pub(all) enum RpcOutcome {
  Result(Json)
  Error(String)
  Closed
}

///|
pub struct PluginConnection {
  conn : @ipc.UdsConn
  manifest : Manifest
  services : HostServices?
  group : @async.TaskGroup[Unit]
  /// 核心发出、还没收到响应的请求：`id → 结局队列`。
  pending : Map[Int32, @aqueue.Queue[RpcOutcome]]
  /// 插件发来的 host 请求，按到达顺序处理。
  host_queue : @aqueue.Queue[(Int32, String, Json)]
  write_lock : @async.Mutex
  /// 两个后台任务的手柄；`close` 时取消，避免关闭连接后读循环永远阻塞在
  /// `read_until` 上（`IoHandle::close` 不会唤醒已挂起的读）。
  mut read_task : @async.Task[Unit]?
  mut host_task : @async.Task[Unit]?
  mut next_id : Int32
  mut closed : Bool
}

///|
/// 连接插件的 socket，并起两个后台任务：读循环 + host 请求处理。
pub async fn PluginConnection::connect(
  group : @async.TaskGroup[Unit],
  socket_path : String,
  manifest : Manifest,
  services : HostServices?,
) -> PluginConnection raise PluginProcessError {
  let conn = @ipc.UdsConn::connect(socket_path) catch {
    _ => raise process_error("连接插件失败：\{socket_path}")
  }
  let connection : PluginConnection = {
    conn,
    manifest,
    services,
    group,
    pending: Map([]),
    host_queue: @aqueue.Queue(kind=@aqueue.Unbounded),
    write_lock: @async.Mutex::Mutex(),
    read_task: None,
    host_task: None,
    next_id: 1,
    closed: false,
  }
  connection.read_task = Some(
    group.spawn(async fn() { connection.read_loop() }),
  )
  connection.host_task = Some(
    group.spawn(async fn() { connection.host_loop() }),
  )
  connection
}

///|
pub fn PluginConnection::manifest(self : PluginConnection) -> Manifest {
  self.manifest
}

///|
pub fn PluginConnection::is_closed(self : PluginConnection) -> Bool {
  self.closed
}

///|
/// 发一个请求并等它的响应。
///
/// - 插件回 `error` → 抛 `PluginProcessError`（带插件给的错误消息）；
/// - `timeout_ms` 到期 → 抛 `PluginProcessError`（超时），迟到的响应会被丢弃；
/// - 连接已断 → 抛 `PluginProcessError`。
pub async fn PluginConnection::request(
  self : PluginConnection,
  method_name : String,
  params : Json,
  timeout_ms~ : Int32 = 10_000,
) -> Json raise PluginProcessError {
  guard !self.closed else {
    raise process_error("插件连接已关闭：\{method_name}")
  }
  let id = self.next_id
  self.next_id = if id + 1 >= PLUGIN_ID_BASE { 1 } else { id + 1 }
  let queue : @aqueue.Queue[RpcOutcome] = @aqueue.Queue(
    kind=@aqueue.Unbounded,
  )
  self.pending[id] = queue
  self.write_line(@ipc.encode_request(id, method_name, params)) catch {
    _ => {
      self.pending.remove(id)
      raise process_error("插件 RPC 写入失败：\{method_name}")
    }
  }
  let outcome = @async.with_timeout_opt(timeout_ms, () => { queue.get() }) catch {
    _ => None
  }
  self.pending.remove(id)
  match outcome {
    Some(RpcOutcome::Result(value)) => value
    Some(RpcOutcome::Error(message)) =>
      raise process_error("插件 RPC 失败：\{method_name}：\{message}")
    Some(RpcOutcome::Closed) =>
      raise process_error("插件连接已关闭：\{method_name}")
    None => raise process_error("插件 RPC 超时（\{timeout_ms}ms）：\{method_name}")
  }
}

///|
/// 关闭连接：唤醒所有等待方（结局 `Closed`），关闭 socket 并取消读循环 /
/// host 处理循环。
pub fn PluginConnection::close(self : PluginConnection) -> Unit {
  // 幂等：`read_loop` 先看到 EOF 时会调用 `shutdown`，但连接与任务仍要收尾。
  self.shutdown()
  self.conn.close()
  match self.read_task {
    Some(task) => task.cancel()
    None => ()
  }
  match self.host_task {
    Some(task) => task.cancel()
    None => ()
  }
}

///|
/// 读循环：按 id 路由 Response，把插件的 Request 排进 host 队列。
async fn PluginConnection::read_loop(self : PluginConnection) -> Unit {
  for ;; {
    if self.closed {
      break
    }
    let line = self.conn.read_until("\n") catch { _ => None }
    match line {
      Some(text) => {
        let trimmed = text.trim()
        if trimmed == "" {
          continue
        }
        if !@ipc.within_limit(trimmed) {
          // 超限帧：没法安全跳到下一帧边界，直接断开。
          break
        }
        match @ipc.decode(trimmed) {
          Some(@ipc.Message::Response(id~, result~, error~)) =>
            self.deliver(id, result, error)
          Some(@ipc.Message::Request(id~, method_name~, params~)) =>
            self.enqueue_host(id, method_name, params)
          Some(@ipc.Message::Event(..)) => ()
          None => ()
        }
      }
      None => break
    }
  }
  self.shutdown()
}

///|
/// host 请求处理循环：一条一条按到达顺序处理，读循环不被慢的 host 调用卡住。
async fn PluginConnection::host_loop(self : PluginConnection) -> Unit {
  for ;; {
    let item = self.host_queue.get() catch { _ => break }
    let (id, method_name, params) = item
    let reply = match self.services {
      Some(services) =>
        handle_host_request(self.manifest, services, method_name, params)
      None => HostReply::Error("host 能力未接入：\{method_name}")
    }
    let line = match reply {
      HostReply::Result(value) => @ipc.encode_response(id, value)
      HostReply::Error(message) =>
        @ipc.encode_response(id, Json::null(), error=message)
    }
    self.write_line(line) catch {
      _ => ()
    }
  }
}

///|
fn PluginConnection::deliver(
  self : PluginConnection,
  id : Int32,
  result : Json,
  error : String,
) -> Unit {
  if id >= PLUGIN_ID_BASE {
    // 插件自己请求的回包，核心不关心。
    return
  }
  match self.pending.get(id) {
    Some(queue) => {
      self.pending.remove(id)
      let outcome = if error != "" {
        RpcOutcome::Error(error)
      } else {
        RpcOutcome::Result(result)
      }
      let _ = queue.try_put(outcome) catch { _ => false }
    }
    // 超时后迟到的响应：没人等了，丢掉。
    None => ()
  }
}

///|
fn PluginConnection::enqueue_host(
  self : PluginConnection,
  id : Int32,
  method_name : String,
  params : Json,
) -> Unit {
  if self.closed {
    return
  }
  let _ = self.host_queue.try_put((id, method_name, params)) catch {
    _ => false
  }
}

///|
fn PluginConnection::shutdown(self : PluginConnection) -> Unit {
  self.closed = true
  for _id, queue in self.pending {
    let _ = queue.try_put(RpcOutcome::Closed) catch { _ => false }
  }
  self.pending.clear()
  self.host_queue.close()
}

///|
async fn PluginConnection::write_line(
  self : PluginConnection,
  line : String,
) -> Unit raise PluginProcessError {
  self.write_lock.acquire()
  defer self.write_lock.release()
  guard !self.closed else { raise process_error("插件连接已关闭") }
  self.conn.write(@utf8.encode(line + "\n")) catch {
    _ => raise process_error("插件连接写入失败")
  }
}
