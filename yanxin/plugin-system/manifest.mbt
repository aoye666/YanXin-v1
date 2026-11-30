///|
/// manifest 错误。
pub(all) suberror ManifestError {
  ManifestError(message~ : String)
}

///|
fn manifest_error(message : String) -> ManifestError {
  ManifestError(message~)
}

///|
/// 当前宿主 API 版本。manifest 的 `apiVersion` 必须等于它（第一版不做兼容窗口）。
pub const HOST_API_VERSION : String = "1"

///|
/// 合法权限清单（**白名单**：manifest 里出现未知权限直接拒绝）。
let known_permissions : Array[String] = [
  "memory.read", "memory.write", "message.send", "channel.read", "storage.write",
  "shell.exec", "network.http",
]

///|
/// 合法能力清单。
let known_capabilities : Array[String] = ["tool", "event", "ui"]

///|
/// 已解析的 manifest。
pub struct Manifest {
  id : String
  version : String
  api_version : String
  plugin_type : String
  entry : String
  permissions : Array[String]
  capabilities : Array[String]
  config_schema : String
  dir : String
}

///|
pub fn Manifest::id(self : Manifest) -> String {
  self.id
}

///|
pub fn Manifest::version(self : Manifest) -> String {
  self.version
}

///|
pub fn Manifest::api_version(self : Manifest) -> String {
  self.api_version
}

///|
pub fn Manifest::plugin_type(self : Manifest) -> String {
  self.plugin_type
}

///|
pub fn Manifest::entry(self : Manifest) -> String {
  self.entry
}

///|
pub fn Manifest::permissions(self : Manifest) -> Array[String] {
  self.permissions
}

///|
pub fn Manifest::capabilities(self : Manifest) -> Array[String] {
  self.capabilities
}

///|
pub fn Manifest::config_schema(self : Manifest) -> String {
  self.config_schema
}

///|
pub fn Manifest::dir(self : Manifest) -> String {
  self.dir
}

///|
/// 是否有某权限。
pub fn Manifest::has_permission(self : Manifest, permission : String) -> Bool {
  self.permissions.contains(permission)
}

///|
/// 取字符串字段；缺失或类型不对都报错。
fn require_string(
  map : Map[String, Json],
  key : String,
) -> String raise ManifestError {
  match map.get(key) {
    Some(String(value)) =>
      if value == "" {
        raise manifest_error("manifest 字段 \{key} 不能为空")
      } else {
        value
      }
    Some(_) => raise manifest_error("manifest 字段 \{key} 必须是字符串")
    None => raise manifest_error("manifest 缺少字段 \{key}")
  }
}

///|
/// 取字符串数组字段；缺失返回空数组，类型不对报错。
fn string_array(
  map : Map[String, Json],
  key : String,
) -> Array[String] raise ManifestError {
  let result : Array[String] = []
  match map.get(key) {
    Some(Array(items)) =>
      for item in items {
        match item {
          String(value) => result.push(value)
          _ =>
            raise manifest_error("manifest 字段 \{key} 必须全是字符串")
        }
      }
    Some(_) =>
      raise manifest_error("manifest 字段 \{key} 必须是字符串数组")
    None => ()
  }
  result
}

///|
/// 解析 manifest JSON 文本。
///
/// 校验项（对应 spec）：
/// 1. 必填字段：id / version / apiVersion / type / entry
/// 2. `apiVersion` 必须等于宿主版本
/// 3. `type` 第一版只支持 `native`
/// 4. `entry` 必须能按当前平台解析（`linux-x64` / `darwin-arm64` / …）
/// 5. `permissions` 必须在白名单里
/// 6. `capabilities` 必须在白名单里
pub fn parse_manifest(
  text : String,
  dir : String,
) -> Manifest raise ManifestError {
  let value = @json.parse(text) catch {
    _ => raise manifest_error("manifest 不是合法 JSON")
  }
  let map = match value {
    Object(map) => map
    _ => raise manifest_error("manifest 顶层必须是对象")
  }
  let id = require_string(map, "id")
  if !id.contains(".") {
    raise manifest_error("manifest.id 建议用 <org>.<name> 形式：\{id}")
  }
  let version = require_string(map, "version")
  let api_version = require_string(map, "apiVersion")
  guard api_version == HOST_API_VERSION else {
    raise manifest_error(
      "apiVersion 不兼容：manifest=\{api_version}，宿主=\{HOST_API_VERSION}",
    )
  }
  let plugin_type = require_string(map, "type")
  guard plugin_type == "native" else {
    raise manifest_error(
      "第一版只支持 type=native，收到 \{plugin_type}",
    )
  }
  // entry 按平台取
  let entry_map = match map.get("entry") {
    Some(Object(value)) => value
    _ => raise manifest_error("manifest 缺少 entry 对象")
  }
  let platform = current_platform()
  let entry = match entry_map.get(platform) {
    Some(String(value)) =>
      if value == "" {
        raise manifest_error("entry.\{platform} 不能为空")
      } else {
        value
      }
    _ =>
      raise manifest_error(
        "entry 缺少当前平台 \{platform} 的可执行文件",
      )
  }
  let permissions = string_array(map, "permissions")
  for permission in permissions {
    guard known_permissions.contains(permission) else {
      raise manifest_error("未知权限：\{permission}")
    }
  }
  let capabilities = string_array(map, "capabilities")
  for capability in capabilities {
    guard known_capabilities.contains(capability) else {
      raise manifest_error("未知能力：\{capability}")
    }
  }
  let config_schema = match map.get("configSchema") {
    Some(value) => value.stringify()
    None => "{}"
  }
  {
    id,
    version,
    api_version,
    plugin_type,
    entry,
    permissions,
    capabilities,
    config_schema,
    dir,
  }
}

///|
/// 当前平台标识（`linux-x64` / `darwin-arm64` / …）。
pub fn current_platform() -> String {
  // 第一版只发布 Linux x64（Q101）；其他平台用环境变量覆盖，便于测试与后续打包。
  match @env.get_env_var("YANXIN_PLATFORM") {
    Some(value) => value
    None => "linux-x64"
  }
}
