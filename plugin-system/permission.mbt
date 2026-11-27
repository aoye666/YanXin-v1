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
