///|
/// 插件声明的一个工具（`plugin/init` 响应或 `tool/list` 结果的 `tools` 数组项）。
///
/// 形状：`{name, description, risk, parameters}`。
/// - `risk`：`"read"` / `"write"` / `"dangerous"`，与 `tool-runtime` 的 `Risk` 对齐；
/// - `parameters`：JSON Schema **字符串**（对象形式也收，会 `stringify`）。
pub struct PluginToolInfo {
  name : String
  description : String
  risk : String
  parameters : String
}

///|
pub fn PluginToolInfo::name(self : PluginToolInfo) -> String {
  self.name
}

///|
pub fn PluginToolInfo::description(self : PluginToolInfo) -> String {
  self.description
}

///|
pub fn PluginToolInfo::risk(self : PluginToolInfo) -> String {
  self.risk
}

///|
pub fn PluginToolInfo::parameters(self : PluginToolInfo) -> String {
  self.parameters
}

///|
fn field_string(
  map : Map[String, Json],
  key : String,
  default~ : String = "",
) -> String {
  match map.get(key) {
    Some(String(value)) => value
    _ => default
  }
}

///|
/// 从 RPC 结果里解析 `tools` 数组。
///
/// 宽容但不乱收：名字为空的项跳过，重名的只留第一个，`risk` 缺失就是空串
/// （由 `tool-runtime` 按「未知即危险」处理）。
pub fn parse_plugin_tools(result : Json) -> Array[PluginToolInfo] {
  let tools : Array[PluginToolInfo] = []
  let items = match result {
    Object(map) =>
      match map.get("tools") {
        Some(Array(items)) => items
        _ => []
      }
    _ => []
  }
  for item in items {
    match item {
      Object(map) => {
        let name = field_string(map, "name")
        if name == "" {
          continue
        }
        let mut duplicated = false
        for existing in tools {
          if existing.name == name {
            duplicated = true
          }
        }
        if duplicated {
          continue
        }
        let parameters = match map.get("parameters") {
          Some(String(text)) => text
          Some(value) => value.stringify()
          None => "{}"
        }
        tools.push({
          name,
          description: field_string(map, "description"),
          risk: field_string(map, "risk"),
          parameters,
        })
      }
      _ => ()
    }
  }
  tools
}

///|
/// 发 `plugin/init`：传 manifest、用户配置与数据目录。
///
/// `config` 里固定带上 `data_dir` 与 `agent_dir`（`<data_dir>/agents/<agent_id>`），
/// 插件靠它定位自己的世界文件、人格文件；用户配置里同名键会被核心覆盖。
///
/// 返回插件在响应里声明的工具（`tools` 数组）。
pub async fn init_plugin(
  proc : PluginProcess,
  config : Json,
  data_dir~ : String = "",
  agent_id~ : String = "",
) -> Array[PluginToolInfo] raise PluginProcessError {
  let manifest = proc.manifest()
  let permissions : Array[Json] = []
  for permission in manifest.permissions() {
    permissions.push(Json::string(permission))
  }
  let capabilities : Array[Json] = []
  for capability in manifest.capabilities() {
    capabilities.push(Json::string(capability))
  }
  // 复制一份再改：不污染调用方传进来的配置对象。
  let config_fields : Map[String, Json] = Map([])
  match config {
    Object(map) =>
      for key, value in map {
        config_fields[key] = value
      }
    _ => ()
  }
  if data_dir != "" {
    config_fields["data_dir"] = Json::string(data_dir)
  }
  if agent_id != "" {
    config_fields["agent_id"] = Json::string(agent_id)
    config_fields["agent_dir"] = Json::string(data_dir + "/agents/" + agent_id)
  }
  let params = Json::object({
    "id": Json::string(manifest.id()),
    "version": Json::string(manifest.version()),
    "apiVersion": Json::string(manifest.api_version()),
    "permissions": Json::array(permissions),
    "capabilities": Json::array(capabilities),
    "config": Json::object(config_fields),
  })
  let result = proc.call("plugin/init", params) catch {
    _ => raise process_error("plugin/init 失败：\{manifest.id()}")
  }
  parse_plugin_tools(result)
}

///|
/// 发 `plugin/start`：插件开始工作。
pub async fn start_plugin(
  proc : PluginProcess,
) -> Unit raise PluginProcessError {
  let _ = proc.call("plugin/start", Json::null()) catch {
    _ => raise process_error("plugin/start 失败：\{proc.manifest().id()}")
  }
}

///|
/// 发 `plugin/stop`：插件优雅停止。
pub async fn stop_plugin(proc : PluginProcess) -> Unit raise PluginProcessError {
  let _ = proc.call("plugin/stop", Json::null()) catch {
    _ => raise process_error("plugin/stop 失败：\{proc.manifest().id()}")
  }
}

///|
/// 发 `plugin/health`：健康检查。
pub async fn health_plugin(
  proc : PluginProcess,
) -> Json raise PluginProcessError {
  proc.call("plugin/health", Json::null())
}

///|
/// 发 `tool/list`：拉插件当前提供的工具列表（需要 `tool` 能力）。
///
/// `plugin/init` 没声明工具、但声明了 `tool` 能力的插件，用它补拉。
pub async fn list_plugin_tools(
  proc : PluginProcess,
) -> Array[PluginToolInfo] raise PluginProcessError {
  let result = proc.call("tool/list", Json::null())
  parse_plugin_tools(result)
}

///|
/// 发 `tool/call`：调用插件注册的工具（需要 `tool` 能力）。
pub async fn call_tool(
  proc : PluginProcess,
  tool_name : String,
  args : Json,
) -> Json raise PluginProcessError {
  let params = Json::object({
    "name": Json::string(tool_name),
    "arguments": args,
  })
  proc.call("tool/call", params)
}

///|
/// 发 `event/dispatch`：向插件推送事件（需要 `event` 能力）。
pub async fn dispatch_event(
  proc : PluginProcess,
  event : String,
  data : Json,
) -> Unit raise PluginProcessError {
  let params = Json::object({ "event": Json::string(event), "data": data })
  let _ = proc.call("event/dispatch", params) catch {
    // 能力门拒绝要保留 `permission_denied` 语义，不能被改写成普通调用失败。
    PluginProcessError::PermissionDenied(message~) =>
      raise PluginProcessError::PermissionDenied(message~)
    _ => raise process_error("event/dispatch 失败：\{event}")
  }
}

///|
/// 一次完整的插件启动：spawn → init → start。
///
/// `services` 非空时同时把 `host/*` 能力挂到这条连接上。
/// 任一环节失败都会 stop 掉进程，避免半启动状态。
pub async fn boot_plugin(
  group : @async.TaskGroup[Unit],
  manifest : Manifest,
  data_dir : String,
  config : Json,
  services~ : HostServices? = None,
) -> PluginProcess raise PluginProcessError {
  let proc = spawn_plugin(group, manifest, data_dir, services~) catch {
    e => raise e
  }
  let agent_id = match services {
    Some(value) => value.agent_id()
    None => ""
  }
  let tools = init_plugin(proc, config, data_dir~, agent_id~) catch {
    _ => {
      proc.stop() catch {
        _ => ()
      }
      raise process_error("插件初始化失败：\{manifest.id()}")
    }
  }
  proc.set_tools(tools)
  start_plugin(proc) catch {
    _ => {
      proc.stop() catch {
        _ => ()
      }
      raise process_error("插件启动失败：\{manifest.id()}")
    }
  }
  proc
}
