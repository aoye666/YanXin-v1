///|
/// 假核心：从核心一侧连上 sidecar 的 socket，按 SPEC 的 RPC 表驱动它
/// （`plugin/init` → `plugin/start` → `tool/call` / `event/dispatch` / `plugin/health`
/// → `plugin/stop`），并回答插件发来的 `host/*` 请求。
///
/// 插件侧发起的请求 id 从 `FIRST_HOST_CALL_ID` 起，核心侧从 1 起，
/// 与真核心（`plugin-system`）的 id 分段一致。
pub struct FakeCore {
  conn : @ipc.UdsConn
  write_lock : @async.Mutex
  results : Map[Int32, Json]
  errors : Map[Int32, String]
  cond : @cond_var.Cond
  mut next_id : Int32
  mut closed : Bool
  host_calls : Array[(String, Json)]
  storage : Map[String, Json]
  mut answer_host : Bool
  mut memory_id : Int32
  mut send_ok : Bool
}

///|
/// 等 socket 文件出现后连接（和真核心 `spawn_plugin` 的做法一致），并起读循环。
pub async fn FakeCore::connect(
  group : @async.TaskGroup[Unit],
  socket_path : String,
  wait_ms~ : Int32 = 3_000,
) -> FakeCore raise Error {
  let mut waited = 0
  while waited < wait_ms {
    let ready = @fs.exists(socket_path) catch { _ => false }
    if ready {
      break
    }
    @async.sleep(10)
    waited = waited + 10
  }
  let conn = @ipc.UdsConn::connect(socket_path) catch {
    _ => raise @sidecar.sidecar_error("连接 sidecar 失败：\{socket_path}")
  }
  let core : FakeCore = {
    conn,
    write_lock: @async.Mutex::Mutex(),
    results: Map([]),
    errors: Map([]),
    cond: @cond_var.Cond::Cond(),
    next_id: 1,
    closed: false,
    host_calls: [],
    storage: Map([]),
    answer_host: true,
    memory_id: 1,
    send_ok: true,
  }
  group.spawn_bg(() => { core.read_loop() }, no_wait=true)
  core
}

///|
async fn FakeCore::write_line(
  self : FakeCore,
  line : String,
) -> Unit raise Error {
  self.write_lock.acquire()
  let written = try {
    self.conn.write(@utf8.encode(line + "\n"))
    true
  } catch {
    _ => false
  }
  self.write_lock.release()
  guard written else { raise @sidecar.sidecar_error("假核心写入失败") }
}

///|
/// 插件发来的 `host/*` 请求怎么回。
fn FakeCore::host_reply(
  self : FakeCore,
  method_name : String,
  params : Json,
) -> (Json, String) {
  match method_name {
    "host/log" => (Json::object({ "ok": Json::boolean(true) }), "")
    "host/storage.get" => {
      let key = @sidecar.json_string(params, "key")
      match self.storage.get(key) {
        Some(value) =>
          (
            Json::object({
              "found": Json::boolean(true),
              "value": value,
            }),
            "",
          )
        None =>
          (
            Json::object({
              "found": Json::boolean(false),
              "value": Json::null(),
            }),
            "",
          )
      }
    }
    "host/storage.set" => {
      let key = @sidecar.json_string(params, "key")
      self.storage[key] = @sidecar.json_field(params, "value")
      (Json::object({ "ok": Json::boolean(true) }), "")
    }
    "host/message.send" =>
      if self.send_ok {
        (
          Json::object({
            "ok": Json::boolean(true),
            "id": Json::string("fake-message-1"),
          }),
          "",
        )
      } else {
        (
          Json::object({
            "ok": Json::boolean(false),
            "denied": Json::string("免打扰时段"),
          }),
          "",
        )
      }
    "host/memory.recall" =>
      (Json::object({ "items": Json::array([]) }), "")
    "host/memory.write" => {
      let id = self.memory_id
      self.memory_id = id + 1
      (Json::object({ "id": Json::number(id.to_double()) }), "")
    }
    _ =>
      (
        Json::null(),
        "permission_denied：未登记的 host 方法 \{method_name}",
      )
  }
}

///|
async fn FakeCore::read_loop(self : FakeCore) -> Unit {
  for ;; {
    let line = self.conn.read_until("\n") catch { _ => break }
    match line {
      Some(text) => {
        let trimmed = text.trim()
        if trimmed == "" {
          continue
        }
        match @ipc.decode(trimmed) {
          Some(@ipc.Message::Request(id~, method_name~, params~)) => {
            self.host_calls.push((method_name, params))
            if self.answer_host {
              let (result, error) = self.host_reply(method_name, params)
              let reply = if error == "" {
                @ipc.encode_response(id, result)
              } else {
                @ipc.encode_response(id, Json::null(), error~)
              }
              let _ = self.write_line(reply) catch { _ => () }
            }
          }
          Some(@ipc.Message::Response(id~, result~, error~)) => {
            if error == "" {
              self.results[id] = result
            } else {
              self.errors[id] = error
            }
            self.cond.broadcast()
          }
          Some(@ipc.Message::Event(..)) => ()
          None => ()
        }
      }
      None => break
    }
  }
  self.closed = true
  self.cond.broadcast()
}

///|
/// 发一个核心 → 插件请求并等响应。插件回 `error` 时抛 `SidecarError`。
pub async fn FakeCore::request(
  self : FakeCore,
  method_name : String,
  params : Json,
  timeout_ms~ : Int32 = 5_000,
) -> Json raise Error {
  guard !self.closed else {
    raise @sidecar.sidecar_error("假核心连接已关闭：\{method_name}")
  }
  let id = self.next_id
  self.next_id = self.next_id + 1
  self.write_line(@ipc.encode_request(id, method_name, params))
  let outcome = @async.with_timeout_opt(timeout_ms, () => {
    for ;; {
      match self.errors.get(id) {
        Some(message) =>
          raise @sidecar.sidecar_error("\{method_name} 失败：\{message}")
        None => ()
      }
      match self.results.get(id) {
        Some(value) => return Some(value)
        None => ()
      }
      if self.closed {
        raise @sidecar.sidecar_error("假核心连接已关闭：\{method_name}")
      }
      self.cond.wait()
    }
    None
  })
  match outcome {
    Some(Some(value)) => value
    _ => raise @sidecar.sidecar_error("请求超时：\{method_name}")
  }
}

///|
/// 同 `request`，但把失败收成 `Err(消息)`，方便测试断言错误路径。
pub async fn FakeCore::call(
  self : FakeCore,
  method_name : String,
  params : Json,
) -> Result[Json, String] {
  let outcome : Result[Json, String] = try {
    Ok(self.request(method_name, params))
  } catch {
    @sidecar.SidecarError::SidecarError(message~) => Err(message)
    _ => Err("请求失败：\{method_name}")
  }
  outcome
}

///|
/// 真核心的启动序列：`plugin/init`（带 manifest 与配置）→ `plugin/start`。
/// 返回 `plugin/init` 的响应（含工具列表）。
pub async fn FakeCore::boot(
  self : FakeCore,
  manifest : Json,
  config : Json,
) -> Json raise Error {
  let init = self.request(
    "plugin/init",
    Json::object({
      "id": @sidecar.json_field(manifest, "id"),
      "version": @sidecar.json_field(manifest, "version"),
      "apiVersion": @sidecar.json_field(manifest, "apiVersion"),
      "permissions": @sidecar.json_field(manifest, "permissions"),
      "capabilities": @sidecar.json_field(manifest, "capabilities"),
      "config": config,
    }),
  )
  let _ = self.request("plugin/start", Json::null())
  init
}

///|
pub async fn FakeCore::call_tool(
  self : FakeCore,
  name : String,
  args : Json,
) -> Json raise Error {
  self.request(
    "tool/call",
    Json::object({ "name": Json::string(name), "arguments": args }),
  )
}

///|
pub async fn FakeCore::dispatch(
  self : FakeCore,
  event : String,
  data : Json,
) -> Json raise Error {
  self.request(
    "event/dispatch",
    Json::object({ "event": Json::string(event), "data": data }),
  )
}

///|
pub async fn FakeCore::health(self : FakeCore) -> Json raise Error {
  self.request("plugin/health", Json::null())
}

///|
pub async fn FakeCore::list_tools(self : FakeCore) -> Json raise Error {
  self.request("tool/list", Json::null())
}

///|
/// 发 `plugin/stop` 并断开连接。
pub async fn FakeCore::stop(self : FakeCore) -> Json raise Error {
  let result = self.request("plugin/stop", Json::null())
  self.close()
  result
}

///|
pub fn FakeCore::close(self : FakeCore) -> Unit {
  self.closed = true
  self.conn.close()
  self.cond.broadcast()
}

///|
/// 插件发来的全部 `host/*` 调用（按到达顺序）。
pub fn FakeCore::host_calls(self : FakeCore) -> Array[(String, Json)] {
  self.host_calls
}

///|
/// 某个 `host/*` 方法被调用的次数。
pub fn FakeCore::host_call_count(self : FakeCore, method_name : String) -> Int {
  let mut count = 0
  for call in self.host_calls {
    if call.0 == method_name {
      count = count + 1
    }
  }
  count
}

///|
pub fn FakeCore::stored(self : FakeCore, key : String) -> Json? {
  self.storage.get(key)
}

///|
/// 是否回答插件的 `host/*` 请求。关掉后插件侧会超时（模拟核心 host 能力缺失）。
pub fn FakeCore::set_answer_host(self : FakeCore, value : Bool) -> Unit {
  self.answer_host = value
}

///|
/// 主动消息是否被核心治理放行。
pub fn FakeCore::set_send_ok(self : FakeCore, value : Bool) -> Unit {
  self.send_ok = value
}
