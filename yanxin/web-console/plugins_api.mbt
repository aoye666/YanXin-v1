///|
/// 插件安装 / 启停 / 配置写接口。
///
/// V1 的插件目录是数据目录下的 `plugins/<id>/manifest.json`；安装动作把
/// 源目录整棵树拷进该位置，再用 plugin-system 的 `parse_manifest` 校验并
/// 写入 `plugins` 注册表。启停与配置直接改 manifest 里的 `enabled` /
/// `config` 字段，列表接口会同时带出注册表里的运行状态。

///|
fn plugin_id_ok(id : String) -> Bool {
  if id == "" || id == "." || id == ".." {
    return false
  }
  for ch in id {
    let numeric = ch >= '0' && ch <= '9'
    let lower = ch >= 'a' && ch <= 'z'
    let upper = ch >= 'A' && ch <= 'Z'
    let symbol = ch == '_' || ch == '-' || ch == '.'
    guard numeric || lower || upper || symbol else { return false }
  }
  true
}

///|
fn plugin_dir(data_dir : String, id : String) -> String {
  data_dir + "/plugins/" + id
}

///|
fn manifest_bool(map : Map[String, Json], key : String) -> Bool {
  match map.get(key) {
    Some(True) => true
    _ => false
  }
}

///|
/// 递归复制源目录；可执行文件保留执行位（sidecar 入口必须是可执行的）。
async fn copy_plugin_tree(src : String, dst : String) -> Unit raise ConsoleError {
  @fs.mkdir(dst, recursive=true, allow_exist=true) catch {
    _ => raise console_error("创建插件目录失败：" + dst)
  }
  let entries = @fs.readdir(src) catch {
    _ => raise console_error("读取插件源目录失败：" + src)
  }
  for entry in entries {
    let from = src + "/" + entry
    let to = dst + "/" + entry
    let kind = @fs.kind(from) catch { _ => @fs.FileKind::Unknown }
    if kind is @fs.FileKind::Directory {
      copy_plugin_tree(from, to)
    } else {
      let data = @fs.read_file(from) catch {
        _ => raise console_error("读取插件文件失败：" + from)
      }
      let executable = @fs.can_execute(from) catch { _ => false }
      let mode : Int = if executable { 493 } else { 420 }
      @fs.write_file(
        to,
        data,
        append=false,
        create_mode=@fs.CreateMode::OpenOrCreate,
        permission=mode,
      ) catch {
        _ => raise console_error("复制插件文件失败：" + from)
      }
    }
  }
}

///|
/// 读取磁盘上的插件 manifest；解析失败返回 `None`。
async fn read_plugin_manifest(
  data_dir : String,
  id : String,
) -> Map[String, Json]? {
  let path = plugin_dir(data_dir, id) + "/manifest.json"
  let raw = @fs.read_file(path) catch { _ => return None }
  let text = raw.text() catch { _ => return None }
  let parsed = @json.parse(text) catch { _ => return None }
  match parsed {
    Object(map) => Some(map)
    _ => None
  }
}

///|
async fn write_plugin_manifest(
  data_dir : String,
  id : String,
  map : Map[String, Json],
) -> Bool {
  let path = plugin_dir(data_dir, id) + "/manifest.json"
  let content = Json::object(map).stringify() + "\n"
  try {
    @fs.write_file(
      path,
      @utf8.encode(content),
      append=false,
      create_mode=@fs.CreateMode::OpenOrCreate,
      permission=384,
    )
    true
  } catch {
    _ => false
  }
}

///|
/// 返回插件 manifest 的核心字段视图（列表也复用这个形状）。
fn plugin_manifest_view(
  id : String,
  map : Map[String, Json],
  path : String,
) -> Json {
  let config_schema = match map.get("configSchema") {
    Some(value) => value.stringify()
    None => "{}"
  }
  let config = match map.get("config") {
    Some(value) => value
    None => Json::object(Map([]))
  }
  let permissions : Array[Json] = []
  match map.get("permissions") {
    Some(Array(items)) =>
      for item in items {
        match item {
          String(text) => permissions.push(Json::string(text))
          _ => ()
        }
      }
    _ => ()
  }
  let capabilities : Array[Json] = []
  match map.get("capabilities") {
    Some(Array(items)) =>
      for item in items {
        match item {
          String(text) => capabilities.push(Json::string(text))
          _ => ()
        }
      }
    _ => ()
  }
  Json::object({
    "id": Json::string(id),
    "package": Json::string(match map.get("package") {
      Some(String(text)) => text
      _ => ""
    }),
    "version": Json::string(match map.get("version") {
      Some(String(text)) => text
      _ => ""
    }),
    "enabled": Json::boolean(manifest_bool(map, "enabled")),
    "status": Json::string("inactive"),
    "permissions": Json::array(permissions),
    "capabilities": Json::array(capabilities),
    "config_schema": Json::string(config_schema),
    "config": config,
    "path": Json::string(path),
  })
}

///|
/// 把源目录安装成插件；`source` 为空时只登记已在 `plugins/<id>/` 的目录。
pub async fn install_plugin(
  app : ConsoleApp,
  id : String,
  source : String,
) -> ConfigResult {
  guard app.data_dir != "" else { return ConfigErr("数据目录为空，无法安装插件") }
  guard id == "" || plugin_id_ok(id) else {
    return ConfigErr("非法插件 id：" + id)
  }
  let source_real : String = if source != "" {
    let resolved = @fs.realpath(source) catch { _ => "" }
    if resolved == "" {
      return ConfigErr("插件源目录不存在：" + source)
    }
    resolved
  } else {
    ""
  }
  // 未给 source 时，从既有 plugins/<id> 读取；给了 source 则先读源 manifest，
  // 校验通过后再拷，避免把坏插件写进数据目录。
  let manifest_dir = if source_real != "" {
    source_real
  } else {
    plugin_dir(app.data_dir, id)
  }
  let manifest_text = @fs.read_file(manifest_dir + "/manifest.json") catch {
    _ => return ConfigErr("找不到插件 manifest：" + manifest_dir)
  }
  let text = manifest_text.text() catch { _ => return ConfigErr("读取 manifest 失败") }
  let probe_dir = plugin_dir(app.data_dir, id)
  let manifest = @plugin-system.parse_manifest(text, probe_dir) catch {
    _ => return ConfigErr("manifest 校验失败")
  }
  let actual_id = if id == "" { manifest.id() } else { id }
  guard plugin_id_ok(actual_id) else {
    return ConfigErr("manifest.id 非法：" + actual_id)
  }
  guard actual_id == manifest.id() else {
    return ConfigErr(
      "插件 id 与 manifest 不一致：" + actual_id + " != " + manifest.id(),
    )
  }
  let target_dir = plugin_dir(app.data_dir, actual_id)
  if source_real != "" {
    let target_real = @fs.realpath(target_dir) catch { _ => target_dir }
    if target_real != source_real {
      let target_exists = @fs.exists(target_dir) catch { _ => false }
      if target_exists {
        let removed = try {
          @fs.rmdir(target_dir, recursive=true)
          true
        } catch {
          _ => false
        }
        if !removed {
          return ConfigErr("清理旧插件目录失败：" + target_dir)
        }
      }
      let copied = try {
        copy_plugin_tree(source_real, target_dir)
        true
      } catch {
        _ => false
      }
      if !copied {
        return ConfigErr("复制插件失败")
      }
    }
  } else {
    let manifest_exists = @fs.exists(target_dir + "/manifest.json") catch {
      _ => false
    }
    if !manifest_exists {
      return ConfigErr("插件目录缺少 manifest：" + target_dir)
    }
  }
  // 安装默认启用；最新 manifest 从 target 再解析一次，dir 指向安装位置。
  let target_map = match read_plugin_manifest(app.data_dir, actual_id) {
    Some(map) => map
    None => return ConfigErr("安装后读取 manifest 失败")
  }
  target_map["enabled"] = Json::boolean(true)
  if !write_plugin_manifest(app.data_dir, actual_id, target_map) {
    return ConfigErr("写入 manifest 失败")
  }
  let final_text = @fs.read_file(target_dir + "/manifest.json") catch {
    _ => return ConfigErr("安装后读取 manifest 失败")
  }
  let final_content = final_text.text() catch { _ => return ConfigErr("读取 manifest 失败") }
  let final_manifest = @plugin-system.parse_manifest(final_content, target_dir) catch {
    _ => return ConfigErr("安装后 manifest 校验失败")
  }
  let registered = try {
    @plugin-system.register_plugin(app.db, final_manifest)
    true
  } catch {
    _ => false
  }
  if !registered {
    @fs.rmdir(target_dir, recursive=true) catch { _ => () }
    return ConfigErr("注册插件失败（plugins 表不可用？）")
  }
  let installed_map = read_plugin_manifest(app.data_dir, actual_id) catch {
    _ => None
  }
  let view_map = match installed_map {
    Some(map) => map
    None => target_map
  }
  ConfigOk(plugin_manifest_view(
    actual_id,
    view_map,
    target_dir + "/manifest.json",
  ))
}

///|
/// 启停 / 配置插件：只改传进来的字段，其余保持不动。
pub async fn update_plugin(
  app : ConsoleApp,
  id : String,
  enabled~ : Bool? = None,
  config~ : Json? = None,
) -> ConfigResult {
  guard plugin_id_ok(id) else { return ConfigErr("非法插件 id") }
  let map = match read_plugin_manifest(app.data_dir, id) {
    Some(value) => value
    None => return ConfigErr("找不到插件：" + id)
  }
  let mut changed = false
  match enabled {
    Some(value) => {
      map["enabled"] = Json::boolean(value)
      changed = true
    }
    None => ()
  }
  match config {
    Some(value) => {
      map["config"] = value
      changed = true
    }
    None => ()
  }
  guard changed else { return ConfigErr("没有要修改的字段（enabled / config）") }
  if !write_plugin_manifest(app.data_dir, id, map) {
    return ConfigErr("写入 manifest 失败")
  }
  // 如果注册表里已有这条记录，启用/禁用会同步成 inactive / inactive?
  // V1 控制台本轮只持久化开关与配置，真正的 sidecar 启停由插件运行时负责；
  // 这里不伪造 active 状态，避免把「未启动」显示成「运行中」。
  let final_map = read_plugin_manifest(app.data_dir, id) catch { _ => None }
  let view_map = match final_map {
    Some(value) => value
    None => map
  }
  ConfigOk(plugin_manifest_view(
    id,
    view_map,
    plugin_dir(app.data_dir, id) + "/manifest.json",
  ))
}
