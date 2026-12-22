///|
/// 插件发起的宿主调用的回执。
priv enum Outcome {
  Ok(Json)
  Err(String)
}

///|
/// 插件自用 id 的起点。核心的请求 id 从 1 起递增，插件从 1000001 起，
/// 两个方向在同一条连接上不会撞 id。
pub const FIRST_HOST_CALL_ID : Int32 = 1_000_001

///|
/// 宿主调用默认超时（毫秒）。
///
/// 核心侧的 host 能力没落地时，调用会超时；调用方必须把超时当失败
/// （事件留在 pending 队列里等重试），不能当成功。
pub const HOST_CALL_TIMEOUT_MS : Int32 = 5_000

///|
/// `host/log` 的超时（毫秒）：日志是旁路，不等满 5 秒。
pub const LOG_CALL_TIMEOUT_MS : Int32 = 1_000

///|
/// 看门狗拍点（毫秒）：定期广播条件变量，让等待中的 host 调用能核对截止时间。
pub const WATCHDOG_TICK_MS : Int32 = 50

///|
/// 插件侧的 RPC 通道。
///
/// 核心是 client、插件是 server（`plugin-system/process.mbt` 的约定），
/// 所以同一条连接上两个方向都有请求：读循环把核心的 Request 分派给处理任务，
/// 把核心对插件 host 调用的 Response 按 id 路由回等待的任务。
///
/// 等待方睡在条件变量上：回执到达或连接断开时立刻被唤醒；超时靠看门狗
/// 拍点核对截止时间（条件变量本身没有带超时的 wait）。
priv struct Channel {
  conn : @ipc.UdsConn
  write_lock : @async.Mutex
  outcomes : Map[Int32, Outcome]
  pending : Map[Int32, Bool]
  cond : @cond_var.Cond
  mut next_id : Int32
  mut closed : Bool
}

///|
fn Channel::new(conn : @ipc.UdsConn) -> Channel {
  {
    conn,
    write_lock: @async.Mutex::Mutex(),
    outcomes: Map([]),
    pending: Map([]),
    cond: @cond_var.Cond::Cond(),
    next_id: FIRST_HOST_CALL_ID,
    closed: false,
  }
}

///|
/// 写一行（串行化：多个任务可能同时往连接上写）。
async fn Channel::write_line(
  self : Channel,
  line : String,
) -> Unit raise SidecarError {
  self.write_lock.acquire()
  let written = try {
    self.conn.write(@utf8.encode(line + "\n"))
    true
  } catch {
    _ => false
  }
  self.write_lock.release()
  guard written else { raise sidecar_error("插件连接写入失败") }
}

///|
/// 回一个 JSON-RPC 响应；连接已断就静默丢弃。
async fn Channel::respond(
  self : Channel,
  id : Int32,
  result : Json,
  error~ : String = "",
) -> Unit {
  let _ = self.write_line(@ipc.encode_response(id, result, error~)) catch {
    _ => ()
  }
}

///|
/// 发起一次插件 → 核心调用并等回执。
async fn Channel::call(
  self : Channel,
  method_name : String,
  params : Json,
  timeout_ms~ : Int32 = HOST_CALL_TIMEOUT_MS,
) -> Json raise SidecarError {
  guard !self.closed else {
    raise sidecar_error("宿主连接已关闭：\{method_name}")
  }
  let id = self.next_id
  self.next_id = self.next_id + 1
  self.pending[id] = true
  let line = @ipc.encode_request(id, method_name, params)
  self.write_lock.acquire()
  let written = try {
    self.conn.write(@utf8.encode(line + "\n"))
    true
  } catch {
    _ => false
  }
  self.write_lock.release()
  guard written else {
    self.pending.remove(id)
    raise sidecar_error("宿主连接写入失败：\{method_name}")
  }
  let deadline = @env.now().reinterpret_as_int64() + timeout_ms.to_int64()
  for ;; {
    match self.outcomes.get(id) {
      Some(Outcome::Ok(value)) => return value
      Some(Outcome::Err(message)) =>
        raise sidecar_error("\{method_name} 被核心拒绝：\{message}")
      None => ()
    }
    if self.closed {
      raise sidecar_error("宿主连接已关闭：\{method_name}")
    }
    if @env.now().reinterpret_as_int64() >= deadline {
      // 超时：撤掉等待位，迟到的回执会被丢弃。
      self.pending.remove(id)
      raise sidecar_error("宿主调用超时（\{timeout_ms}ms）：\{method_name}")
    }
    // 回执到达 / 连接断开 / 看门狗拍点都会广播；这里只等，不 catch，
    // 任务被取消时取消信号原样往上走。
    self.cond.wait()
  }
  raise sidecar_error("宿主调用失败：\{method_name}")
}

///|
/// 路由一条核心对插件 host 调用的回执。
fn Channel::deliver(self : Channel, id : Int32, outcome : Outcome) -> Unit {
  if self.pending.contains(id) {
    self.pending.remove(id)
    self.outcomes[id] = outcome
    // 多个 host 调用可能同时在等，广播让每个等待者各自核对 id。
    self.cond.broadcast()
  }
}

///|
/// 连接断开：唤醒所有等待中的 host 调用（它们会以「连接已关闭」失败）。
fn Channel::mark_closed(self : Channel) -> Unit {
  self.closed = true
  self.cond.broadcast()
}

///|
/// 宿主能力的 RPC 实现：把 `Host` 的方法翻译成 SPEC 的 `host/*` 请求。
priv struct RpcHost {
  channel : Channel
  mut granted : Array[String]
}

///|
fn RpcHost::new(channel : Channel, granted : Array[String]) -> RpcHost {
  { channel, granted, }
}

///|
/// 按 `plugin/init` 传进来的权限收敛授权集合（核心只授予声明过的能力）。
fn RpcHost::grant(self : RpcHost, permissions : Array[String]) -> Unit {
  self.granted = permissions
}

///|
/// 本地预判权限：没被授予的能力直接拒绝，不往核心发请求。
fn RpcHost::require(
  self : RpcHost,
  permission : String,
  method_name : String,
) -> Unit raise SidecarError {
  guard self.granted.contains(permission) else {
    raise sidecar_error(
      "permission_denied：插件未获授 \{permission}，不能调用 \{method_name}",
    )
  }
}

///|
impl Host for RpcHost with log(self, level, message) {
  let params = Json::object({
    "level": Json::string(level),
    "message": Json::string(message),
  })
  let sent = try {
    // 日志是旁路，不等满 5 秒。
    let _ = self.channel.call("host/log", params, timeout_ms=LOG_CALL_TIMEOUT_MS)
    true
  } catch {
    _ => false
  }
  if !sent {
    // 核心不可达时退回 stderr（核心把插件的 stdout/stderr 留给日志）。
    eprintln("[yanzhi-sidecar] \{level} \{message}")
  }
}

///|
impl Host for RpcHost with storage_get(self, key) {
  // 读自己的命名空间不需要权限（核心按 plugin_id 隔离）；写才要 storage.write。
  let result = self.channel.call(
    "host/storage.get",
    Json::object({ "key": Json::string(key) }),
  )
  match result {
    Object(map) =>
      match map.get("found") {
        Some(True) =>
          match map.get("value") {
            Some(value) => Some(value)
            None => Some(Json::null())
          }
        _ => None
      }
    _ => None
  }
}

///|
impl Host for RpcHost with storage_set(self, key, value) {
  self.require("storage.write", "host/storage.set")
  let _ = self.channel.call(
    "host/storage.set",
    Json::object({ "key": Json::string(key), "value": value }),
  )
}

///|
impl Host for RpcHost with message_send(
  self,
  channel,
  target,
  content,
  reason,
  urgency,
) {
  self.require("message.send", "host/message.send")
  self.channel.call(
    "host/message.send",
    Json::object({
      "channel": Json::string(channel),
      "target": Json::string(target),
      "content": Json::string(content),
      "reason": Json::string(reason),
      // 核心按字符串读 urgency（0-100 的十进制文本），治理策略自己解释。
      "urgency": Json::string(urgency.to_string()),
    }),
  )
}

///|
impl Host for RpcHost with memory_recall(self, scope, scope_id, query, limit) {
  self.require("memory.read", "host/memory.recall")
  self.channel.call(
    "host/memory.recall",
    Json::object({
      "scope": Json::string(scope),
      "scope_id": Json::string(scope_id),
      "query": Json::string(query),
      "limit": Json::number(limit.to_double()),
    }),
  )
}

///|
impl Host for RpcHost with memory_write(
  self,
  scope,
  scope_id,
  kind,
  content,
  source,
  visibility,
) {
  self.require("memory.write", "host/memory.write")
  self.channel.call(
    "host/memory.write",
    Json::object({
      "scope": Json::string(scope),
      "scope_id": Json::string(scope_id),
      "kind": Json::string(kind),
      "content": Json::string(content),
      "source": Json::string(source),
      "visibility": Json::string(visibility),
    }),
  )
}
