///|
/// 研志 Agent 包错误。
pub(all) suberror PackageError {
  PackageError(message~ : String)
}

///|
pub fn package_error(message : String) -> PackageError {
  PackageError::PackageError(message~)
}

///|
/// 一个插件清单项。
pub struct PluginSpec {
  id : String
  path : String
  enabled : Bool
}

///|
pub fn PluginSpec::new(
  id : String,
  path : String,
  enabled~ : Bool = true,
) -> PluginSpec {
  { id, path, enabled, }
}

///|
/// 研志 Agent 包清单。
pub struct PackageManifest {
  id : String
  name : String
  version : String
  api_version : String
  requires_yanxin : String
  modes : Array[String]
  plugins : Array[PluginSpec]
  world_template : String
  tick_seconds : Int32
  persona_skeleton_only : Bool
}

///|
fn json_str(value : Json, key : String) -> String {
  match value {
    Object(map) =>
      match map.get(key) {
        Some(String(text)) => text
        _ => ""
      }
    _ => ""
  }
}

///|
/// 解析版本号 `x.y.z`；非法返回 `None`。
pub fn parse_version(text : String) -> (Int32, Int32, Int32)? {
  let parts = text.split(".").collect().map(fn(item) { item.to_owned() })
  if parts.length() != 3 {
    return None
  }
  let major = @string.parse_int(parts[0]) catch { _ => return None }
  let minor = @string.parse_int(parts[1]) catch { _ => return None }
  let patch = @string.parse_int(parts[2]) catch { _ => return None }
  Some((major, minor, patch))
}

///|
/// 比较语义版本：`a > b` 返回 1，相等 0，小于 -1。
pub fn compare_version(a : String, b : String) -> Int32 raise PackageError {
  let left = parse_version(a) catch {
    _ => raise package_error("版本号非法：\{a}")
  }
  let right = parse_version(b) catch {
    _ => raise package_error("版本号非法：\{b}")
  }
  match (left, right) {
    (Some(x), Some(y)) => {
      let c1 = x.0.compare(y.0)
      if c1 != 0 {
        return c1
      }
      let c2 = x.1.compare(y.1)
      if c2 != 0 {
        return c2
      }
      x.2.compare(y.2)
    }
    _ => raise package_error("版本号非法")
  }
}

///|
/// 检查 `>=min` 约束。
pub fn satisfies(
  version : String,
  requirement : String,
) -> Bool raise PackageError {
  let trimmed = requirement.trim().to_owned()
  let min = if trimmed.has_prefix(">=") {
    trimmed[2:].trim().to_owned()
  } else {
    trimmed
  }
  let order = compare_version(version, min) catch {
    _ => raise package_error("版本比较失败")
  }
  order >= 0
}

///|
/// 解析包清单。
pub fn parse_manifest(value : Json) -> PackageManifest raise PackageError {
  let id = json_str(value, "id")
  guard id != "" else { raise package_error("清单缺少 id") }
  let version = json_str(value, "version")
  guard version != "" else { raise package_error("清单缺少 version") }
  let api_version = json_str(value, "apiVersion")
  guard api_version != "" else {
    raise package_error("清单缺少 apiVersion")
  }
  let requires = match value {
    Object(map) =>
      match map.get("requires") {
        Some(Object(fields)) =>
          match fields.get("yanxin") {
            Some(String(text)) => text
            _ => ">=0.1.0"
          }
        _ => ">=0.1.0"
      }
    _ => ">=0.1.0"
  }
  let modes : Array[String] = []
  match value {
    Object(map) =>
      match map.get("modes") {
        Some(Array(items)) =>
          for item in items {
            match item {
              String(text) => modes.push(text)
              _ => ()
            }
          }
        _ => ()
      }
    _ => ()
  }
  guard modes.length() > 0 else { raise package_error("清单缺少 modes") }
  let plugins : Array[PluginSpec] = []
  match value {
    Object(map) =>
      match map.get("plugins") {
        Some(Array(items)) =>
          for item in items {
            let plugin_id = json_str(item, "id")
            if plugin_id == "" {
              continue
            }
            let enabled = match item {
              Object(fields) =>
                match fields.get("enabled") {
                  Some(True) => true
                  Some(False) => false
                  _ => true
                }
              _ => true
            }
            plugins.push(
              PluginSpec::new(plugin_id, json_str(item, "path"), enabled~),
            )
          }
        _ => ()
      }
    _ => ()
  }
  guard plugins.length() > 0 else {
    raise package_error("清单缺少 plugins")
  }
  let (world_template, tick_seconds) = match value {
    Object(map) =>
      match map.get("world") {
        Some(Object(fields)) => {
          let template = match fields.get("template") {
            Some(String(text)) => text
            _ => "default"
          }
          let tick = match fields.get("tickSeconds") {
            Some(Number(number, ..)) => number.to_int()
            _ => 60
          }
          (template, tick)
        }
        _ => ("default", 60)
      }
    _ => ("default", 60)
  }
  let persona_skeleton_only = match value {
    Object(map) =>
      match map.get("persona") {
        Some(Object(fields)) =>
          match fields.get("skeletonOnly") {
            Some(True) => true
            Some(False) => false
            _ => true
          }
        _ => true
      }
    _ => true
  }
  {
    id,
    name: json_str(value, "name"),
    version,
    api_version,
    requires_yanxin: requires,
    modes,
    plugins,
    world_template,
    tick_seconds,
    persona_skeleton_only,
  }
}

///|
/// 内置研志包清单（代码内置，避免依赖外部文件）。
pub fn builtin_manifest() -> PackageManifest {
  {
    id: "yanzhi",
    name: "研志",
    version: "0.1.0",
    api_version: "1",
    requires_yanxin: ">=0.1.0",
    modes: ["companion", "work", "group", "world"],
    plugins: [
      PluginSpec::new("yanzhi.world", "plugins/world"),
      PluginSpec::new("yanzhi.companion", "plugins/companion"),
      PluginSpec::new("yanzhi.group", "plugins/group"),
      PluginSpec::new("yanzhi.media", "plugins/media"),
      PluginSpec::new("yanzhi.preset", "plugins/preset"),
    ],
    world_template: "default",
    tick_seconds: 60,
    persona_skeleton_only: true,
  }
}

///|
/// 校验清单与研心版本约束。
pub fn validate_manifest(
  manifest : PackageManifest,
  yanxin_version : String,
) -> Unit raise PackageError {
  guard manifest.persona_skeleton_only else {
    raise package_error(
      "研志包只允许写人格骨架（persona.skeletonOnly 必须为 true）",
    )
  }
  guard manifest.tick_seconds >= 30 else {
    raise package_error(
      "世界 tick 不得小于 30 秒：\{manifest.tick_seconds}",
    )
  }
  let version_ok = satisfies(yanxin_version, manifest.requires_yanxin) catch {
    _ => false
  }
  guard version_ok else {
    raise package_error(
      "研心版本不满足：需要 \{manifest.requires_yanxin}，当前 \{yanxin_version}",
    )
  }
  for plugin in manifest.plugins {
    guard plugin.id != "" && plugin.path != "" else {
      raise package_error("插件清单项缺少 id 或 path")
    }
  }
  // 包清单声明的模式必须是研心内置模式（四模式由 agent-engine 提供）。
  let available : Array[String] = []
  for mode in @agent-engine.builtin_modes() {
    available.push(mode.kind().to_string())
  }
  for mode in manifest.modes {
    guard available.contains(mode) else {
      raise package_error("未知模式：\{mode}")
    }
  }
}
