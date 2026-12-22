///|
/// 权限错误。
pub(all) suberror PermissionError {
  PermissionError(message~ : String)
}

///|
fn permission_error(message : String) -> PermissionError {
  PermissionError::PermissionError(message~)
}

///|
/// 全部已知权限（与 manifest 白名单一致）。
pub let all_permissions : Array[String] = [
  "memory.read", "memory.write", "message.send", "channel.read", "storage.write",
  "shell.exec", "network.http",
]

///|
/// 危险权限（需要用户显式确认）。
let dangerous_permissions : Array[String] = ["shell.exec", "network.http"]

///|
/// 判定插件是否有某权限；没有则抛 `permission_denied`。
///
/// **每次 RPC 调用都要判定**，不缓存「已授权」——插件可能在运行期被改 manifest。
pub fn require_permission(
  manifest : Manifest,
  permission : String,
) -> Unit raise PermissionError {
  guard all_permissions.contains(permission) else {
    raise permission_error("未知权限：\{permission}")
  }
  guard manifest.has_permission(permission) else {
    raise permission_error(
      "permission_denied：插件 \{manifest.id()} 未声明 \{permission}",
    )
  }
}

///|
/// 判定是否危险权限（安装时用于「是否弹二次确认」）。
pub fn is_dangerous(permission : String) -> Bool {
  dangerous_permissions.contains(permission)
}

///|
/// 全部已知能力（与 manifest 白名单一致）。
pub let all_capabilities : Array[String] = ["tool", "event", "ui"]

///|
/// 判定插件是否声明了某能力；没有则抛 `permission_denied`。
///
/// 能力决定核心 → 插件方向哪些 RPC 方法可用（`tool/call` / `event/dispatch`）。
pub fn require_capability(
  manifest : Manifest,
  capability : String,
) -> Unit raise PermissionError {
  guard all_capabilities.contains(capability) else {
    raise permission_error("未知能力：\{capability}")
  }
  guard manifest.capabilities().contains(capability) else {
    raise permission_error(
      "permission_denied：插件 \{manifest.id()} 未声明能力 \{capability}",
    )
  }
}

///|
/// 核心 → 插件的 RPC 权限判定。
///
/// - 生命周期方法（`plugin/init|start|stop|health`、`tool/list`）由核心驱动，不设门；
/// - `tool/call` 要 `tool` 能力，`event/dispatch` 要 `event` 能力；
/// - **没登记的方法一律拒绝**（fail-closed）：新增 RPC 方法必须先在这里登记，
///   否则会被当成越权调用。
///
/// 每次调用都判定，不缓存「已授权」——manifest 可能在运行期被改。
pub fn check_rpc_permission(
  manifest : Manifest,
  method_name : String,
) -> Unit raise PermissionError {
  match method_name {
    "plugin/init" | "plugin/start" | "plugin/stop" | "plugin/health" => ()
    "tool/list" | "tool/call" => require_capability(manifest, "tool")
    "event/dispatch" => require_capability(manifest, "event")
    _ =>
      raise permission_error(
        "permission_denied：未登记的 RPC 方法 \{method_name}",
      )
  }
}

///|
/// 插件 → 核心的 host 方法权限判定。
///
/// - `host/log` 与 `host/storage.get` 不设门：日志只往核心写，读的是插件自己的
///   存储命名空间（拿不到别人的）；
/// - `host/storage.set` 要 `storage.write`，`host/message.send` 要 `message.send`，
///   `host/memory.recall` 要 `memory.read`，`host/memory.write` 要 `memory.write`；
/// - 没登记的 host 方法一律拒绝（fail-closed）。
pub fn check_host_permission(
  manifest : Manifest,
  method_name : String,
) -> Unit raise PermissionError {
  match method_name {
    "host/log" | "host/storage.get" => ()
    "host/storage.set" => require_permission(manifest, "storage.write")
    "host/message.send" => require_permission(manifest, "message.send")
    "host/memory.recall" => require_permission(manifest, "memory.read")
    "host/memory.write" => require_permission(manifest, "memory.write")
    _ =>
      raise permission_error(
        "permission_denied：未登记的 host 方法 \{method_name}",
      )
  }
}

///|
/// 列出 manifest 里的危险权限（安装向导用）。
pub fn dangerous_of(manifest : Manifest) -> Array[String] {
  let result : Array[String] = []
  for permission in manifest.permissions() {
    if is_dangerous(permission) {
      result.push(permission)
    }
  }
  result
}
