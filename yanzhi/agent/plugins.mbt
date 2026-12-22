///|
/// 官方插件的 manifest 真值来源：各插件包的 `build_manifest()`。
///
/// 安装器把这份 manifest 写进 `plugins/<id>/manifest.json`，旁听控制台
/// （读 `enabled` / `configSchema`）与 plugin-system（读权限 / 入口）都从同一份
/// JSON 出发，避免两边各写一份拼错的 manifest。
pub fn plugin_manifest(id : String) -> Json {
  match id {
    "yanzhi.world" => @world.build_manifest()
    "yanzhi.companion" => @companion.build_manifest()
    "yanzhi.group" => @group.build_manifest()
    "yanzhi.media" => @media.build_manifest()
    "yanzhi.preset" => @preset.build_manifest()
    _ => fallback_manifest(id)
  }
}

///|
/// 非内置插件（或自定义包）的兜底 manifest：字段齐全，能在 plugin-system 过校验。
fn fallback_manifest(id : String) -> Json {
  let plugin_id = if id.contains(".") { id } else { "yanzhi." + id }
  Json::object({
    "id": Json::string(plugin_id),
    "version": Json::string("0.1.0"),
    "apiVersion": Json::string(@plugin-system.HOST_API_VERSION),
    "type": Json::string("native"),
    "entry": Json::object({ "linux-x64": Json::string("bin/plugin") }),
    "permissions": Json::array([]),
    "capabilities": Json::array([]),
    "configSchema": Json::object({
      "type": Json::string("object"),
      "properties": Json::object({}),
    }),
    "enabled": Json::boolean(true),
    "package": Json::string("yanzhi"),
  })
}

///|
/// 用插件清单项的 `enabled` 覆盖 manifest 里的值（安装器以包清单为准），
/// 并把 `package` 写成 Agent 包 id。
pub fn stamp_manifest(manifest : Json, enabled : Bool, package_id : String) -> Json {
  match manifest {
    Object(map) => {
      let copy : Map[String, Json] = Map([])
      for key, value in map {
        copy[key] = value
      }
      copy["enabled"] = Json::boolean(enabled)
      copy["package"] = Json::string(package_id)
      Json::object(copy)
    }
    _ => manifest
  }
}
