///|
/// sidecar 运行时错误。
pub(all) suberror SidecarError {
  SidecarError(message~ : String)
}

///|
pub fn sidecar_error(message : String) -> SidecarError {
  SidecarError::SidecarError(message~)
}

///|
/// 插件工具描述。字段与 `tool-runtime` 的 `PluginToolSpec` 一一对应，
/// 核心拿到后可以直接 `register_plugin_tools`，不需要再转换。
///
/// - `risk`：`read` / `write` / `dangerous`（与 tool-runtime 的 `Risk` 对齐）。
/// - `parameters`：JSON Schema 文本（工具入参）。
pub struct ToolSpec {
  name : String
  description : String
  risk : String
  parameters : String
}

///|
pub fn ToolSpec::new(
  name : String,
  description : String,
  risk~ : String = "read",
  parameters~ : String = "{}",
) -> ToolSpec {
  { name, description, risk, parameters, }
}

///|
pub fn ToolSpec::name(self : ToolSpec) -> String {
  self.name
}

///|
pub fn ToolSpec::risk(self : ToolSpec) -> String {
  self.risk
}

///|
pub fn ToolSpec::to_json(self : ToolSpec) -> Json {
  Json::object({
    "name": Json::string(self.name),
    "description": Json::string(self.description),
    "risk": Json::string(self.risk),
    "parameters": Json::string(self.parameters),
  })
}

///|
/// 工具列表的 JSON 形态（`plugin/init` 响应与 `tool/list` 共用）。
pub fn tools_json(tools : Array[ToolSpec]) -> Json {
  Json::array(tools.map(fn(item) { item.to_json() }))
}

///|
/// 宿主能力（插件 → 核心）。方法与 SPEC-plugin-system 的 RPC 表逐条对应：
/// `host/log`、`host/storage.get|set`、`host/message.send`、`host/memory.recall|write`。
///
/// 实现由运行时提供（`RpcHost`）；测试用 `testkit` 里的记录型假宿主。
/// 插件**不**自己实现这些能力，只通过它请求基底。
pub(open) trait Host {
  async fn log(Self, level : String, message : String) -> Unit raise SidecarError
  async fn storage_get(Self, key : String) -> Json? raise SidecarError
  async fn storage_set(Self, key : String, value : Json) -> Unit raise SidecarError
  async fn message_send(
    Self,
    channel : String,
    target : String,
    content : String,
    reason : String,
    urgency : Int32,
  ) -> Json raise SidecarError
  async fn memory_recall(
    Self,
    scope : String,
    scope_id : String,
    query : String,
    limit : Int32,
  ) -> Json raise SidecarError
  async fn memory_write(
    Self,
    scope : String,
    scope_id : String,
    kind : String,
    content : String,
    source : String,
    visibility : String,
  ) -> Json raise SidecarError
}

///|
/// 后台任务启动器：插件在 `start` 里用它起循环（世界的 60 秒拍等）。
///
/// 任务在连接断开 / 插件停止时由运行时取消。任务抛错等于插件崩溃
/// （sidecar 退出，核心按退避重启），所以循环类任务要自己兜住可恢复的错误。
pub struct Background {
  group : @async.TaskGroup[Unit]
}

///|
pub fn Background::spawn(self : Background, task : async () -> Unit) -> Unit {
  self.group.spawn_bg(task, no_wait=true)
}

///|
/// 一个官方插件的 sidecar 实现。
///
/// 生命周期与 SPEC-plugin-system 的 RPC 表一致：
/// `plugin/init`（传配置）→ `plugin/start`（开始工作）→ `plugin/health` /
/// `tool/call` / `event/dispatch` → `plugin/stop`（优雅停止）。
pub(open) trait Plugin {
  /// manifest（plugin-system 格式）；运行时用它取权限声明。
  fn manifest(Self) -> Json

  /// `plugin/init`：核心传用户配置（`config`）。
  async fn init(Self, config : Json, host : &Host) -> Unit raise SidecarError

  /// `plugin/start`：开始工作，可起后台任务。
  fn start(Self, background : Background, host : &Host) -> Unit raise SidecarError

  /// `plugin/stop`：优雅停止（连接还活着时调用，可以做最后一次宿主调用）。
  async fn stop(Self) -> Unit

  /// `plugin/health`：健康检查，`status` 为 `healthy` / `ok` 时核心认为健康。
  fn health(Self) -> Json

  /// 工具列表（`plugin/init` 响应与 `tool/list` 都返回它）。
  fn tools(Self) -> Array[ToolSpec]

  /// `tool/call`：按名字执行工具。
  async fn call_tool(Self, name : String, args : Json) -> Json raise SidecarError

  /// `event/dispatch`：核心推送事件。
  async fn on_event(Self, event : String, data : Json) -> Json raise SidecarError
}
