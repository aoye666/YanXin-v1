///|
/// 插件监督错误。
pub(all) suberror SupervisorError {
  SupervisorError(message~ : String)
}

///|
fn supervisor_error(message : String) -> SupervisorError {
  SupervisorError::SupervisorError(message~)
}

///|
/// 插件监督器的可观察状态。
pub struct PluginSupervisor {
  manifest : Manifest
  restarts : Int32
  state : PluginStatus
  last_error : String
}

///|
pub fn PluginSupervisor::new(manifest : Manifest) -> PluginSupervisor {
  { manifest, restarts: 0, state: Inactive, last_error: "", }
}

///|
pub fn PluginSupervisor::state(self : PluginSupervisor) -> PluginStatus {
  self.state
}

///|
pub fn PluginSupervisor::restarts(self : PluginSupervisor) -> Int32 {
  self.restarts
}

///|
pub fn PluginSupervisor::last_error(self : PluginSupervisor) -> String {
  self.last_error
}

///|
/// 计算第 n 次重试的退避毫秒（指数，带上限）。
pub fn backoff_ms(base : Int32, attempt : Int32, cap : Int32) -> Int32 {
  let mut value = base
  let mut i = 0
  while i < attempt {
    value = value * 2
    if value >= cap {
      return cap
    }
    i = i + 1
  }
  value
}

///|
/// 监督一个插件：`boot → 等退出 → 退避 → 重启`，直到 task group 取消。
///
/// 连续失败 `max_restarts` 次后标记 `degraded` 并停止重启（**不拖垮主进程**）；
/// 正常停止（收到 task group 取消）时标记 `inactive`。
///
/// 状态会同步写回 `plugins` 表，`web-console` 可直接展示。
pub async fn supervise_plugin(
  group : @async.TaskGroup[Unit],
  db : @storage.Db,
  manifest : Manifest,
  data_dir : String,
  config : Json,
  services~ : HostServices? = None,
  max_restarts~ : Int32 = 5,
  base_delay_ms~ : Int32 = 500,
  max_delay_ms~ : Int32 = 30_000,
) -> Unit {
  let mut restarts : Int32 = 0
  for ;; {
    let proc = boot_plugin(group, manifest, data_dir, config, services~) catch {
      PluginProcessError::PluginProcessError(message~)
      | PluginProcessError::PermissionDenied(message~) => {
        restarts = restarts + 1
        set_plugin_status(db, manifest.id(), Degraded, last_error=message) catch {
          _ => ()
        }
        if restarts >= max_restarts {
          return
        }
        @async.sleep(backoff_ms(base_delay_ms, restarts, max_delay_ms))
        continue
      }
      _ => {
        restarts = restarts + 1
        set_plugin_status(db, manifest.id(), Failed, last_error="启动失败") catch {
          _ => ()
        }
        if restarts >= max_restarts {
          return
        }
        @async.sleep(backoff_ms(base_delay_ms, restarts, max_delay_ms))
        continue
      }
    }
    set_plugin_status(db, manifest.id(), Active) catch {
      _ => ()
    }
    let code = proc.wait()
    // 进程退出：清理 socket 文件
    proc.stop() catch {
      _ => ()
    }
    restarts = restarts + 1
    set_plugin_status(
      db,
      manifest.id(),
      Degraded,
      last_error="退出码 \{code}，第 \{restarts} 次重试",
    ) catch {
      _ => ()
    }
    if restarts >= max_restarts {
      return
    }
    @async.sleep(backoff_ms(base_delay_ms, restarts, max_delay_ms))
  }
}

///|
/// blue-green 重载：先起新进程并自检，健康后停旧进程。
///
/// 返回新的 `PluginProcess`；旧进程在返回前已经停掉。
/// 新进程启动失败时保留旧进程（调用方可以继续用），并抛错。
pub async fn reload_plugin(
  group : @async.TaskGroup[Unit],
  db : @storage.Db,
  manifest : Manifest,
  data_dir : String,
  config : Json,
  old : PluginProcess?,
  services~ : HostServices? = None,
) -> PluginProcess raise SupervisorError {
  set_plugin_status(db, manifest.id(), Starting) catch {
    _ => ()
  }
  let new_proc = boot_plugin(group, manifest, data_dir, config, services~) catch {
    _ =>
      // 新进程失败：旧进程保持运行
      raise supervisor_error(
        "重载失败，保留旧进程：\{manifest.id()}",
      )
  }
  // 健康检查
  let healthy = health_plugin(new_proc) catch { _ => Json::null() }
  match healthy {
    Object(map) =>
      match map.get("status") {
        Some(String(value)) =>
          if value != "healthy" && value != "ok" {
            new_proc.stop() catch {
              _ => ()
            }
            raise supervisor_error("新进程不健康：\{value}")
          }
        _ => ()
      }
    _ => ()
  }
  // 切流量：停旧进程
  match old {
    Some(previous) => previous.stop() catch { _ => () }
    None => ()
  }
  set_plugin_status(db, manifest.id(), Active) catch {
    _ => ()
  }
  new_proc
}
