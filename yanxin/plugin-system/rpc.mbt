///|
/// 发 `plugin/init`：传 manifest 与用户配置。
///
/// 插件应在收到后完成自身初始化（注册工具/订阅事件），返回 `{"ok": true}`。
pub async fn init_plugin(
  proc : PluginProcess,
  config : Json,
) -> Unit raise PluginProcessError {
  let manifest = proc.manifest()
  let permissions : Array[Json] = []
  for permission in manifest.permissions() {
    permissions.push(Json::string(permission))
  }
  let capabilities : Array[Json] = []
  for capability in manifest.capabilities() {
    capabilities.push(Json::string(capability))
  }
  let params = Json::object({
    "id": Json::string(manifest.id()),
    "version": Json::string(manifest.version()),
    "apiVersion": Json::string(manifest.api_version()),
    "permissions": Json::array(permissions),
    "capabilities": Json::array(capabilities),
    "config": config,
  })
  let _ = proc.call("plugin/init", params) catch {
    _ => raise process_error("plugin/init 失败：\{manifest.id()}")
  }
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
/// 发 `tool/call`：调用插件注册的工具。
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
/// 发 `event/dispatch`：向插件推送事件。
pub async fn dispatch_event(
  proc : PluginProcess,
  event : String,
  data : Json,
) -> Unit raise PluginProcessError {
  let params = Json::object({ "event": Json::string(event), "data": data })
  let _ = proc.call("event/dispatch", params) catch {
    _ => raise process_error("event/dispatch 失败：\{event}")
  }
}

///|
/// 一次完整的插件启动：spawn → init → start。
///
/// 任一环节失败都会 stop 掉进程，避免半启动状态。
pub async fn boot_plugin(
  group : @async.TaskGroup[Unit],
  manifest : Manifest,
  data_dir : String,
  config : Json,
) -> PluginProcess raise PluginProcessError {
  let proc = spawn_plugin(group, manifest, data_dir) catch { e => raise e }
  init_plugin(proc, config) catch {
    _ => {
      proc.stop() catch {
        _ => ()
      }
      raise process_error("插件初始化失败：\{manifest.id()}")
    }
  }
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
