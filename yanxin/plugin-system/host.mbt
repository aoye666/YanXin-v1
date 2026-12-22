///|
/// 宿主能力：插件 → 核心的 RPC（`host/*`）。
///
/// 传输复用插件那条 UDS 连接（见 `connection.mbt` 的 id 路由），这里只管
/// 「方法 → 权限判定 → 落库 / 落日志 / 转交核心」。每个方法都先过
/// `check_host_permission`：manifest 没声明的权限一律回 `permission_denied`，
/// 不缓存、不信任插件自报。
///
/// 方法与参数形状（插件侧按这个写，不要另起形状）：
///
/// | 方法 | 参数 | 结果 | 权限 |
/// | --- | --- | --- | --- |
/// | `host/log` | `{level, message}` | `{ok:true}` | 无 |
/// | `host/storage.get` | `{key}` | `{found, value}` | 无（只能读自己的命名空间） |
/// | `host/storage.set` | `{key, value}` | `{ok:true}` | `storage.write` |
/// | `host/message.send` | `{channel, target, content, reason, urgency}` | `{ok, id?, denied?}` | `message.send` |
/// | `host/memory.recall` | `{scope, scope_id, query, limit}` | `{items:[…]}` | `memory.read` |
/// | `host/memory.write` | `{scope, scope_id, kind, content, source, visibility}` | `{id}` | `memory.write` |

///|
/// 宿主能力错误（存储、记忆、日志落盘失败等）。
pub(all) suberror HostError {
  HostError(message~ : String)
}

///|
fn host_error(message : String) -> HostError {
  HostError::HostError(message~)
}

///|
/// 一次 host 调用的结局：`Result` 写回 JSON-RPC `result`，`Error` 写回 `error`。
pub(all) enum HostReply {
  Result(Json)
  Error(String)
}

///|
/// 核心注入的宿主服务。
///|
/// 记忆后端：核心注入的 `host/memory.recall` / `host/memory.write` 实现。
///
/// 第一个参数是 `"recall"` 或 `"write"`，第二个是插件传来的 params，返回值
/// 直接作为这次 host 调用的结局。`tool-runtime` 的 `memory_host_backend` 是接
/// `memory` 包的现成实现。
///
/// 为什么不在这里直接调 `memory` 包：`plugin-system` 只提供宿主能力，记忆的
/// 桶 / 可见性 / 召回规则是 `memory` 的业务；而且 `memory` 依赖 `llm-gateway`，
/// 让宿主层跟着模型网关一起编译、一起坏，不值。
pub type HostMemoryBackend = async (String, Json) -> HostReply

///|
/// 核心注入的宿主服务。
pub struct HostServices {
  /// 插件存储落库的数据库。
  db : @storage.Db
  /// 核心日志器：`host/log` 写这里，记录带 `plugin_id`。
  logger : @log.Logger
  /// 插件归属的 Agent（`plugin/init` 的 `config.agent_dir` 用它拼）。
  agent_id : String
  /// 主动发消息：核心治理（频率 / 免打扰 / 配额）后决定，返回
  /// `{ok:true, id?}` 或 `{ok:false, denied}`。
  send_message : async (Json) -> Json
  /// 记忆后端；`None` 表示核心没接记忆，`host/memory.*` 直接报错。
  memory : HostMemoryBackend?
}

///|
pub fn HostServices::new(
  db : @storage.Db,
  logger : @log.Logger,
  agent_id : String,
  send_message : async (Json) -> Json,
  memory~ : HostMemoryBackend? = None,
) -> HostServices {
  { db, logger, agent_id, send_message, memory, }
}

///|
pub fn HostServices::agent_id(self : HostServices) -> String {
  self.agent_id
}

///|
fn param_string(params : Json, key : String, default~ : String = "") -> String {
  match params {
    Object(map) =>
      match map.get(key) {
        Some(String(value)) => value
        _ => default
      }
    _ => default
  }
}

///|
///|
fn param_json(params : Json, key : String) -> Json? {
  match params {
    Object(map) => map.get(key)
    _ => None
  }
}

///|
///|
/// 存储 key 合法性：`[A-Za-z0-9._:/-]`，1..=128 字符；再拒绝 `.`/`..` 路径片段。
///
/// 存储值落 SQLite，本不经过文件系统；但 key 按路径风格命名（如 `world/tick`），
/// 拒绝穿越片段，避免将来把存储镜像到文件时留下隐患。
fn valid_storage_key(key : String) -> Bool {
  if key == "" || key.length() > 128 {
    return false
  }
  for segment in key.split("/") {
    if segment == "." || segment == ".." {
      return false
    }
  }
  for ch in key {
    let ok = (ch >= 'a' && ch <= 'z') ||
      (ch >= 'A' && ch <= 'Z') ||
      (ch >= '0' && ch <= '9') ||
      ch == '.' ||
      ch == '_' ||
      ch == '-' ||
      ch == ':' ||
      ch == '/'
    if !ok {
      return false
    }
  }
  true
}

///|
/// 读插件存储：`(plugin_id, key)` 命名空间，值是 JSON。
pub fn plugin_storage_get(
  db : @storage.Db,
  plugin_id : String,
  key : String,
) -> Json? raise HostError {
  guard valid_storage_key(key) else {
    raise host_error("存储 key 非法：\{key}")
  }
  let sql = "SELECT value FROM plugin_storage WHERE plugin_id = '" +
    escape_sql(plugin_id) +
    "' AND key = '" +
    escape_sql(key) +
    "' LIMIT 1"
  let text = db.query_text(sql) catch {
    _ => raise host_error("读取插件存储失败：\{plugin_id}/\{key}")
  }
  match text {
    Some(value) =>
      Some(
        @json.parse(value) catch {
          _ => raise host_error("插件存储值损坏：\{plugin_id}/\{key}")
        },
      )
    None => None
  }
}

///|
/// 写插件存储（覆盖同 key）。
pub fn plugin_storage_set(
  db : @storage.Db,
  plugin_id : String,
  key : String,
  value : Json,
) -> Unit raise HostError {
  guard valid_storage_key(key) else {
    raise host_error("存储 key 非法：\{key}")
  }
  let sql = "INSERT OR REPLACE INTO plugin_storage (plugin_id, key, value, updated_at)" +
    " VALUES ('" +
    escape_sql(plugin_id) +
    "', '" +
    escape_sql(key) +
    "', '" +
    escape_sql(value.stringify()) +
    "', " +
    @env.now().to_string() +
    ")"
  db.exec(sql) catch {
    _ => raise host_error("写入插件存储失败：\{plugin_id}/\{key}")
  }
}

///|
/// 治理留痕：插件的写操作（存储 / 发消息 / 写记忆）在核心日志里留一条，
/// 只记元数据，不记内容。
async fn log_host_event(
  services : HostServices,
  plugin_id : String,
  event : String,
  metadata : Json,
) -> Unit {
  let record = @log.LogRecord::new(
    level=@log.Info,
    module_name="plugin",
    message="[\{plugin_id}] \{event}",
    category="host",
    plugin_id~,
    event~,
    metadata~,
  )
  services.logger.write(record)
}

///|
/// 一次 host 调用的完整处理：权限判定 → 分派。
///
/// 不抛错：失败一律变成 `HostReply::Error`（JSON-RPC `error`），由调用方写回插件。
pub async fn handle_host_request(
  manifest : Manifest,
  services : HostServices,
  method_name : String,
  params : Json,
) -> HostReply {
  let denied : String? = try {
    check_host_permission(manifest, method_name)
    None
  } catch {
    PermissionError::PermissionError(message~) => Some(message)
  }
  match denied {
    Some(message) => return HostReply::Error(message)
    None => ()
  }
  let plugin_id = manifest.id()
  match method_name {
    "host/log" => host_log(plugin_id, services, params)
    "host/storage.get" => host_storage_get(plugin_id, services, params)
    "host/storage.set" => host_storage_set(plugin_id, services, params)
    "host/message.send" => host_message_send(plugin_id, services, params)
    "host/memory.recall" | "host/memory.write" => {
      let backend = match services.memory {
        Some(value) => value
        None =>
          return HostReply::Error("host/memory.*：核心未接入记忆")
      }
      let op = if method_name == "host/memory.recall" {
        "recall"
      } else {
        "write"
      }
      backend(op, params) catch {
        _ => HostReply::Error("host/memory.*：处理失败")
      }
    }
    _ => HostReply::Error("permission_denied：未登记的 host 方法 \{method_name}")
  }
}

///|
/// `host/log`：`{level, message}` → `{ok:true}`，写核心日志（带 `plugin_id` 前缀）。
async fn host_log(
  plugin_id : String,
  services : HostServices,
  params : Json,
) -> HostReply {
  let message = param_string(params, "message")
  guard message != "" else {
    return HostReply::Error("host/log：message 不能为空")
  }
  let level = match param_string(params, "level", default="info") {
    "info" => @log.Info
    "warn" | "warning" => @log.Warn
    "error" => @log.Error
    "debug" => @log.Debug
    "trace" => @log.Trace
    other => return HostReply::Error("host/log：未知级别 \{other}")
  }
  let record = @log.LogRecord::new(
    level~,
    module_name="plugin",
    message="[\{plugin_id}] \{message}",
    category="host/log",
    plugin_id~,
    event="host/log",
  )
  services.logger.write(record)
  HostReply::Result(Json::object({ "ok": Json::boolean(true) }))
}

///|
/// `host/storage.get`：`{key}` → `{found, value}`。
fn host_storage_get(
  plugin_id : String,
  services : HostServices,
  params : Json,
) -> HostReply {
  let key = param_string(params, "key")
  guard key != "" else {
    return HostReply::Error("host/storage.get：key 不能为空")
  }
  let stored = plugin_storage_get(services.db, plugin_id, key) catch {
    HostError::HostError(message~) => return HostReply::Error(message)
  }
  match stored {
    Some(value) =>
      HostReply::Result(
        Json::object({ "found": Json::boolean(true), "value": value }),
      )
    None =>
      HostReply::Result(
        Json::object({
          "found": Json::boolean(false),
          "value": Json::null(),
        }),
      )
  }
}

///|
/// `host/storage.set`：`{key, value}` → `{ok:true}`（需 `storage.write`）。
async fn host_storage_set(
  plugin_id : String,
  services : HostServices,
  params : Json,
) -> HostReply {
  let key = param_string(params, "key")
  guard key != "" else {
    return HostReply::Error("host/storage.set：key 不能为空")
  }
  let value = match param_json(params, "value") {
    Some(inner) => inner
    None => return HostReply::Error("host/storage.set：缺少 value")
  }
  plugin_storage_set(services.db, plugin_id, key, value) catch {
    HostError::HostError(message~) => return HostReply::Error(message)
  }
  log_host_event(
    services,
    plugin_id,
    "host/storage.set",
    Json::object({
      "key": Json::string(key),
      "bytes": Json::number(value.stringify().length().to_double()),
    }),
  )
  HostReply::Result(Json::object({ "ok": Json::boolean(true) }))
}

///|
/// `host/message.send`：`{channel, target, content, reason, urgency}` →
/// `{ok, id?, denied?}`（需 `message.send`）。
///
/// 插件只**请求**；频率、免打扰、配额由核心在 `send_message` 回调里治理。
async fn host_message_send(
  plugin_id : String,
  services : HostServices,
  params : Json,
) -> HostReply {
  let channel = param_string(params, "channel")
  let target = param_string(params, "target")
  let content = param_string(params, "content")
  guard channel != "" else {
    return HostReply::Error("host/message.send：channel 不能为空")
  }
  guard target != "" else {
    return HostReply::Error("host/message.send：target 不能为空")
  }
  guard content != "" else {
    return HostReply::Error("host/message.send：content 不能为空")
  }
  // 只把契约里的五个字段交给核心，插件塞进来的其它字段直接丢掉。
  let request = Json::object({
    "channel": Json::string(channel),
    "target": Json::string(target),
    "content": Json::string(content),
    "reason": Json::string(param_string(params, "reason")),
    "urgency": Json::string(param_string(params, "urgency")),
  })
  let outcome = (services.send_message)(request) catch { _ => Json::null() }
  let fields : Map[String, Json] = Map([])
  let ok = match outcome {
    Object(map) =>
      match map.get("ok") {
        Some(True) => true
        _ => false
      }
    _ => false
  }
  fields["ok"] = Json::boolean(ok)
  match outcome {
    Object(map) =>
      for key in ["id", "denied"] {
        match map.get(key) {
          Some(value) => fields[key] = value
          None => ()
        }
      }
    _ => ()
  }
  if !ok && !fields.contains("denied") {
    fields["denied"] = Json::string("核心未受理")
  }
  log_host_event(
    services,
    plugin_id,
    "host/message.send",
    Json::object({
      "channel": Json::string(channel),
      "target": Json::string(target),
      "ok": Json::boolean(ok),
      "bytes": Json::number(content.length().to_double()),
    }),
  )
  HostReply::Result(Json::object(fields))
}
