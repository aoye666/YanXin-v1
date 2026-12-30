///|
/// MoonBit 插件 SDK（供插件作者依赖）。
///
/// 插件是独立进程（`native sidecar`），核心按 `--ipc <socket>` 启动它；
/// SDK 负责 bind UDS、握手、方法分派、事件订阅与 `host/*` 调用，
/// 插件作者只需 `register_tool` / `register_event` 然后 `serve`：
///
/// ```
/// async fn main() {
///   let sdk = @plugin-system.PluginSdk::new()
///   sdk.register_tool(
///     @plugin-system.SdkToolSpec::new("echo", "回显", risk="read"),
///     async fn(_name, args) { args },
///   )
///   sdk.register_event("message", async fn(_event, data) {
///     let _ = sdk.host_log("info", "收到事件：\{data.stringify()}") catch { _ => () }
///   })
///   match @plugin-system.socket_path_arg() {
///     Some(path) => sdk.serve(path) catch { _ => () }
///     None => ()
///   }
/// }
/// ```
///
/// 请求 id 分段与 `connection.mbt` 对称：核心 → 插件用 `[1, PLUGIN_ID_BASE)`，
/// 插件 → 核心（`host/*`）从 `PLUGIN_ID_BASE` 起，两个方向在同一条 UDS 上并发。
pub(all) suberror SdkError {
  SdkError(message~ : String)
}

///|
fn sdk_error(message : String) -> SdkError {
  SdkError::SdkError(message~)
}

///|
/// 插件侧工具处理函数：`(tool_name, arguments) -> result JSON`。
pub type SdkToolHandler = async (String, Json) -> Json

///|
/// 插件侧事件处理函数：`(event, data) -> Unit`。
pub type SdkEventHandler = async (String, Json) -> Unit

///|
/// 登记给核心的工具声明（`plugin/init` / `tool/list` 的 `tools` 数组项）。
pub struct SdkToolSpec {
  name : String
  description : String
  risk : String
  parameters : String
}

///|
pub fn SdkToolSpec::new(
  name : String,
  description : String,
  risk~ : String = "read",
  parameters~ : String = "{}",
) -> SdkToolSpec {
  { name, description, risk, parameters, }
}

///|
/// SDK 侧一次 `host/*` 调用的结局。
pub(all) enum SdkRpcOutcome {
  SdkResult(Json)
  SdkError(String)
  SdkClosed
}

///|
/// SDK 的可变运行状态（放在 `@ref.Ref` 里，保证 copy 后的 `PluginSdk` 共享状态）。
struct SdkState {
  mut server : @ipc.UdsServer?
  mut conn : @ipc.UdsConn?
  mut next_id : Int32
  mut config : Json
  mut started : Bool
  mut stopped : Bool
  mut closed : Bool
}

///|
/// 插件 SDK 运行时：持有一条与核心的 UDS 连接，双向分派 JSON-RPC。
pub struct PluginSdk {
  write_lock : @async.Mutex
  pending : Map[Int32, @aqueue.Queue[SdkRpcOutcome]]
  tools : Map[String, (SdkToolSpec, SdkToolHandler)]
  events : Map[String, Array[SdkEventHandler]]
  state : @ref.Ref[SdkState]
}

///|
/// 从进程命令行取 `--ipc <socket>`（核心 `spawn_plugin` 的启动约定）。
pub fn socket_path_arg() -> String? {
  let args = @env.args()
  let mut i = 0
  while i < args.length() - 1 {
    if args[i] == "--ipc" {
      return Some(args[i + 1])
    }
    i = i + 1
  }
  None
}

///|
/// 建一个空的 SDK 实例，先注册工具与事件，再调 `serve`。
pub fn PluginSdk::new() -> PluginSdk {
  let state : SdkState = {
    server: None,
    conn: None,
    next_id: PLUGIN_ID_BASE,
    config: Json::null(),
    started: false,
    stopped: false,
    closed: true,
  }
  {
    write_lock: @async.Mutex::Mutex(),
    pending: Map([]),
    tools: Map([]),
    events: Map([]),
    state: @ref.Ref(state),
  }
}

///|
/// 注册工具声明与处理函数（同名后注册覆盖）。
pub fn PluginSdk::register_tool(
  self : PluginSdk,
  spec : SdkToolSpec,
  handler : SdkToolHandler,
) -> Unit {
  self.tools[spec.name] = (spec, handler)
}

///|
/// 订阅事件；`event = "*"` 表示订阅全部事件（在具名订阅之后触发）。
pub fn PluginSdk::register_event(
  self : PluginSdk,
  event : String,
  handler : SdkEventHandler,
) -> Unit {
  match self.events.get(event) {
    Some(handlers) => handlers.push(handler)
    None => self.events[event] = [handler]
  }
}

///|
/// 核心在 `plugin/init` 里下发的用户配置。
pub fn PluginSdk::config(self : PluginSdk) -> Json {
  self.state.val.config
}

///|
/// 是否已收到 `plugin/start`。
pub fn PluginSdk::is_started(self : PluginSdk) -> Bool {
  self.state.val.started
}

///|
/// 是否已收到 `plugin/stop`。
pub fn PluginSdk::is_stopped(self : PluginSdk) -> Bool {
  self.state.val.stopped
}

///|
/// 连接是否已关闭。
pub fn PluginSdk::is_closed(self : PluginSdk) -> Bool {
  self.state.val.closed
}

///|
/// 当前已注册的工具声明（JSON 数组）。
pub fn PluginSdk::tool_list_json(self : PluginSdk) -> Array[Json] {
  let out : Array[Json] = []
  for _name, item in self.tools {
    let (spec, _handler) = item
    out.push(
      Json::object({
        "name": Json::string(spec.name),
        "description": Json::string(spec.description),
        "risk": Json::string(spec.risk),
        "parameters": Json::string(spec.parameters),
      }),
    )
  }
  out
}

///|
/// 写一行 JSON-RPC 帧（写方向加锁）。
async fn PluginSdk::write_frame(
  self : PluginSdk,
  line : String,
) -> Unit raise SdkError {
  let conn = match self.state.val.conn {
    Some(value) => value
    None => raise sdk_error("SDK 尚未连接核心")
  }
  self.write_lock.acquire()
  defer self.write_lock.release()
  guard !self.state.val.closed else { raise sdk_error("SDK 连接已关闭") }
  conn.write(@utf8.encode(line + "\n")) catch {
    _ => raise sdk_error("SDK 写入核心失败")
  }
}

///|
/// 插件 → 核心的 `host/*` 调用（从 `PLUGIN_ID_BASE` 起分配 id）。
pub async fn PluginSdk::host_call(
  self : PluginSdk,
  method_name : String,
  params : Json,
  timeout_ms~ : Int32 = 10_000,
) -> Json raise SdkError {
  guard !self.state.val.closed else { raise sdk_error("SDK 连接已关闭") }
  let id = self.state.val.next_id
  self.state.val.next_id = if id + 1 >= PLUGIN_ID_BASE + 1_000_000 {
    PLUGIN_ID_BASE
  } else {
    id + 1
  }
  let queue : @aqueue.Queue[SdkRpcOutcome] = @aqueue.Queue(
    kind=@aqueue.Unbounded,
  )
  self.pending[id] = queue
  self.write_frame(@ipc.encode_request(id, method_name, params)) catch {
    _ => {
      self.pending.remove(id)
      raise sdk_error("host 请求发送失败：\{method_name}")
    }
  }
  let outcome = @async.with_timeout_opt(timeout_ms, () => { queue.get() }) catch {
    _ => None
  }
  self.pending.remove(id)
  match outcome {
    Some(SdkRpcOutcome::SdkResult(value)) => value
    Some(SdkRpcOutcome::SdkError(message)) =>
      raise sdk_error("host 调用失败：\{method_name}：\{message}")
    Some(SdkRpcOutcome::SdkClosed) =>
      raise sdk_error("SDK 连接已关闭：\{method_name}")
    None => raise sdk_error("host 调用超时（\{timeout_ms}ms）：\{method_name}")
  }
}

///|
/// `host/log`：`{level, message}` → `{ok:true}`（写核心日志，带 `plugin_id` 前缀）。
pub async fn PluginSdk::host_log(
  self : PluginSdk,
  level : String,
  message : String,
) -> Json raise SdkError {
  self.host_call(
    "host/log",
    Json::object({
      "level": Json::string(level),
      "message": Json::string(message),
    }),
  )
}

///|
/// `host/storage.get`：`{key}` → `{found, value}`。
pub async fn PluginSdk::host_storage_get(
  self : PluginSdk,
  key : String,
) -> Json raise SdkError {
  self.host_call(
    "host/storage.get",
    Json::object({ "key": Json::string(key) }),
  )
}

///|
/// `host/storage.set`：`{key, value}`（需 `storage.write` 权限）。
pub async fn PluginSdk::host_storage_set(
  self : PluginSdk,
  key : String,
  value : Json,
) -> Json raise SdkError {
  self.host_call(
    "host/storage.set",
    Json::object({ "key": Json::string(key), "value": value }),
  )
}

///|
/// `host/message.send`（需 `message.send` 权限；由核心治理频率 / 免打扰 / 配额）。
pub async fn PluginSdk::host_message_send(
  self : PluginSdk,
  channel : String,
  target : String,
  content : String,
  reason~ : String = "",
  urgency~ : String = "",
) -> Json raise SdkError {
  self.host_call(
    "host/message.send",
    Json::object({
      "channel": Json::string(channel),
      "target": Json::string(target),
      "content": Json::string(content),
      "reason": Json::string(reason),
      "urgency": Json::string(urgency),
    }),
  )
}

///|
/// `host/memory.recall`（需 `memory.read` 权限；params 由核心注入的记忆后端解释）。
pub async fn PluginSdk::host_memory_recall(
  self : PluginSdk,
  params : Json,
) -> Json raise SdkError {
  self.host_call("host/memory.recall", params)
}

///|
/// `host/memory.write`（需 `memory.write` 权限）。
pub async fn PluginSdk::host_memory_write(
  self : PluginSdk,
  params : Json,
) -> Json raise SdkError {
  self.host_call("host/memory.write", params)
}

///|
/// 把 `host/*` 的响应投递给等待方。
fn PluginSdk::deliver(
  self : PluginSdk,
  id : Int32,
  result : Json,
  error : String,
) -> Unit {
  match self.pending.get(id) {
    Some(queue) => {
      self.pending.remove(id)
      let outcome = if error != "" {
        SdkRpcOutcome::SdkError(error)
      } else {
        SdkRpcOutcome::SdkResult(result)
      }
      let _ = queue.try_put(outcome) catch { _ => false }
    }
    None => ()
  }
}

///|
/// 触发已订阅的事件处理器；单个处理器失败不影响其它处理器。
async fn dispatch_sdk_events(
  sdk : PluginSdk,
  event : String,
  data : Json,
) -> Unit {
  match sdk.events.get(event) {
    Some(handlers) =>
      for handler in handlers {
        handler(event, data) catch {
          _ => ()
        }
      }
    None => ()
  }
  if event != "*" {
    match sdk.events.get("*") {
      Some(handlers) =>
        for handler in handlers {
          handler(event, data) catch {
            _ => ()
          }
        }
      None => ()
    }
  }
}

///|
/// 处理核心 → 插件的一条请求；返回 `(result, error)`，error 非空则写回 RPC 错误。
async fn handle_core_request(
  sdk : PluginSdk,
  method_name : String,
  params : Json,
) -> (Json, String) {
  match method_name {
    "plugin/init" => {
      let config = match params {
        Object(map) =>
          match map.get("config") {
            Some(value) => value
            None => params
          }
        _ => Json::null()
      }
      sdk.state.val.config = config
      (
        Json::object({
          "ok": Json::boolean(true),
          "tools": Json::array(sdk.tool_list_json()),
        }),
        "",
      )
    }
    "plugin/start" => {
      sdk.state.val.started = true
      (Json::object({ "ok": Json::boolean(true) }), "")
    }
    "plugin/stop" => {
      sdk.state.val.stopped = true
      (Json::object({ "ok": Json::boolean(true) }), "")
    }
    "plugin/health" =>
      (
        Json::object({
          "status": Json::string(
            if sdk.state.val.started { "healthy" } else { "starting" },
          ),
        }),
        "",
      )
    "tool/list" =>
      (Json::object({ "tools": Json::array(sdk.tool_list_json()) }), "")
    "tool/call" => {
      let name = match params {
        Object(map) =>
          match map.get("name") {
            Some(String(value)) => value
            _ => ""
          }
        _ => ""
      }
      let args = match params {
        Object(map) =>
          match map.get("arguments") {
            Some(value) => value
            None => Json::null()
          }
        _ => Json::null()
      }
      match sdk.tools.get(name) {
        Some((_spec, handler)) => {
          let result = handler(name, args) catch {
            _ => return (Json::null(), "工具执行失败：\{name}")
          }
          (result, "")
        }
        None => (Json::null(), "未知工具：\{name}")
      }
    }
    "event/dispatch" => {
      let event = match params {
        Object(map) =>
          match map.get("event") {
            Some(String(value)) => value
            _ => ""
          }
        _ => ""
      }
      let data = match params {
        Object(map) =>
          match map.get("data") {
            Some(value) => value
            None => Json::null()
          }
        _ => Json::null()
      }
      dispatch_sdk_events(sdk, event, data)
      (Json::object({ "ok": Json::boolean(true) }), "")
    }
    _ => (Json::null(), "未知核心方法：\{method_name}")
  }
}

///|
/// 关闭连接与监听 socket（幂等）。
pub fn PluginSdk::close(self : PluginSdk) -> Unit {
  if !self.state.val.closed {
    self.state.val.closed = true
    for _id, queue in self.pending {
      let _ = queue.try_put(SdkRpcOutcome::SdkClosed) catch { _ => false }
    }
    self.pending.clear()
    match self.state.val.conn {
      Some(conn) => conn.close()
      None => ()
    }
  }
  match self.state.val.server {
    Some(server) => {
      server.close()
      self.state.val.server = None
    }
    None => ()
  }
}

///|
/// 读循环：按 id 路由响应，把核心请求分派出去并写回同 id 的响应。
async fn PluginSdk::read_loop(
  self : PluginSdk,
  group : @async.TaskGroup[Unit],
) -> Unit {
  let conn = match self.state.val.conn {
    Some(value) => value
    None => return
  }
  for ;; {
    if self.state.val.closed {
      break
    }
    let line = conn.read_until("\n") catch { _ => None }
    let text = match line {
      Some(value) => value.trim().to_owned()
      None => break
    }
    if text == "" {
      continue
    }
    if !@ipc.within_limit(text) {
      break
    }
    match @ipc.decode(text) {
      Some(@ipc.Message::Response(id~, result~, error~)) =>
        self.deliver(id, result, error)
      Some(@ipc.Message::Request(id~, method_name~, params~)) => {
        // 每个核心请求在独立子任务里执行：工具处理器可能反过来发 host/*
        // 请求并等回包；若直接在读循环里 await 它，就没有人读回包，必然死锁。
        let _ = group.spawn_bg(async fn() {
          let (result, error) = handle_core_request(self, method_name, params)
          let reply = @ipc.encode_response(id, result, error=error)
          self.write_frame(reply) catch {
            _ => ()
          }
          if self.state.val.stopped {
            self.close()
          }
        })
      }
      Some(@ipc.Message::Event(event~, data~)) => {
        dispatch_sdk_events(self, event, data)
      }
      None => ()
    }
  }
  self.close()
}

///|
/// 启动 SDK：bind `socket_path`，等核心连上来，然后进入请求循环直到连接关闭。
pub async fn PluginSdk::serve(
  self : PluginSdk,
  socket_path : String,
) -> Unit raise SdkError {
  guard socket_path != "" else { raise sdk_error("SDK socket 路径不能为空") }
  let server = @ipc.UdsServer::bind(socket_path) catch {
    _ => raise sdk_error("SDK 监听失败：\{socket_path}")
  }
  self.state.val.server = Some(server)
  let conn = server.accept() catch {
    _ => {
      self.close()
      raise sdk_error("SDK 等待核心连接失败：\{socket_path}")
    }
  }
  self.state.val.conn = Some(conn)
  self.state.val.closed = false
  self.state.val.next_id = PLUGIN_ID_BASE
  try {
    @async.with_task_group(group => {
      self.read_loop(group) catch {
        _ => ()
      }
    })
  } catch {
    _ => ()
  }
}
