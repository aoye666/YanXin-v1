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
/// 连续失败窗口：只有「连续失败」达到阈值才判 degraded，成功一次即清零。
///
/// 为什么抽出来：`supervise_plugin` 依赖真实进程与 DB，没法单元测试；
/// 把降级判定做成纯值对象后，阈值语义可以单独测（见 supervisor_test.mbt）。
pub struct ConsecutiveFailures {
  count : Int32
  threshold : Int32
}

///|
pub fn ConsecutiveFailures::new(threshold~ : Int32 = 3) -> ConsecutiveFailures {
  let t = if threshold <= 0 { 3 } else { threshold }
  { count: 0, threshold: t }
}

///|
pub fn ConsecutiveFailures::count(self : ConsecutiveFailures) -> Int32 {
  self.count
}

///|
pub fn ConsecutiveFailures::threshold(self : ConsecutiveFailures) -> Int32 {
  self.threshold
}

///|
/// 记一次失败：返回新的窗口与「是否已达 degraded 阈值」。
pub fn ConsecutiveFailures::record_failure(
  self : ConsecutiveFailures,
) -> (ConsecutiveFailures, Bool) {
  let next = self.count + 1
  ({ count: next, threshold: self.threshold }, next >= self.threshold)
}

///|
/// 记一次成功：连续失败清零。
pub fn ConsecutiveFailures::reset(self : ConsecutiveFailures) -> ConsecutiveFailures {
  { count: 0, threshold: self.threshold }
}

///|
/// 运行中插件进程的登记表：`plugin id → PluginProcess`。
///
/// `supervise_plugin` / `reload_plugin` 在进程可用后登记，进程退出后摘除；
/// 卸载入口（`uninstall_plugin`）通过 `stop_plugin_by_id` 拿进程先停。
///
/// Map 存的是值的浅拷贝：子进程 / UDS 连接句柄是共享的，登记表里那份
/// stop 掉，效果等同于停原进程。
let live_plugins : Map[String, PluginProcess] = Map([])

///|
/// 查询某个插件当前是否有运行中的进程（`event/dispatch` 订阅推送用）。
pub fn live_plugin(id : String) -> PluginProcess? {
  live_plugins.get(id)
}

///|
/// 运行中插件进程的快照（浅拷贝，句柄共享），供事件广播等批量调用。
pub fn live_plugins_snapshot() -> Map[String, PluginProcess] {
  let copy : Map[String, PluginProcess] = Map([])
  for id, proc in live_plugins {
    copy[id] = proc
  }
  copy
}

///|
/// 按插件 id 停止正在运行的进程：卸载 / 停止操作先调它，再删注册表与目录。
///
/// 找不到运行中进程是正常情况（已停 / 只落库没启动过），不报错。
///
/// 标 `noraise`：best-effort 清理（停失败、没找到进程都不抛），调用方
/// 可以在任何上下文直接调。
pub async fn stop_plugin_by_id(id : String) -> Unit noraise {
  match live_plugins.get(id) {
    Some(proc) => {
      proc.stop() catch {
        _ => ()
      }
      live_plugins.remove(id)
    }
    None => ()
  }
}

///|
/// 把一次失败记进连续失败窗口：累计连续失败，达到阈值才标 `degraded`；
/// 没达到先标 `failed`（单次失败不代表持续不可用）。
async fn note_failure(
  db : @storage.Db,
  manifest : Manifest,
  failures : ConsecutiveFailures,
  message : String,
) -> ConsecutiveFailures {
  let (next, degraded) = failures.record_failure()
  set_plugin_status(
    db,
    manifest.id(),
    if degraded { Degraded } else { Failed },
    last_error=message,
  ) catch {
    _ => ()
  }
  next
}

///|
/// 监督一个插件：`boot → 等退出 → 退避 → 重启`，直到 task group 取消。
///
/// 连续失败达到 `degraded_threshold` 次才标 `degraded`（**不拖垮主进程**）；
/// 没达到阈值先标 `failed`。`max_restarts` 次后停止重启。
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
  degraded_threshold~ : Int32 = 3,
) -> Unit {
  let mut restarts : Int32 = 0
  let mut failures = ConsecutiveFailures::new(threshold=degraded_threshold)
  for ;; {
    let proc = boot_plugin(group, manifest, data_dir, config, services~) catch {
      PluginProcessError::PluginProcessError(message~)
      | PluginProcessError::PermissionDenied(message~) => {
        restarts = restarts + 1
        failures = note_failure(db, manifest, failures, message)
        if restarts >= max_restarts {
          live_plugins.remove(manifest.id())
          return
        }
        @async.sleep(backoff_ms(base_delay_ms, restarts, max_delay_ms))
        continue
      }
      _ => {
        restarts = restarts + 1
        failures = note_failure(db, manifest, failures, "启动失败")
        if restarts >= max_restarts {
          live_plugins.remove(manifest.id())
          return
        }
        @async.sleep(backoff_ms(base_delay_ms, restarts, max_delay_ms))
        continue
      }
    }
    // 启动成功：清空连续失败窗口，并登记进程供「按 id 停止」使用
    failures = failures.reset()
    live_plugins[manifest.id()] = proc
    set_plugin_status(db, manifest.id(), Active) catch {
      _ => ()
    }
    let code = proc.wait()
    // 进程退出：清理 socket 文件，并从登记表摘除
    proc.stop() catch {
      _ => ()
    }
    live_plugins.remove(manifest.id())
    restarts = restarts + 1
    failures = note_failure(
      db,
      manifest,
      failures,
      "退出码 \{code}，第 \{restarts} 次重试",
    )
    if restarts >= max_restarts {
      return
    }
    @async.sleep(backoff_ms(base_delay_ms, restarts, max_delay_ms))
  }
}

///|
/// 切流量用的 drain 钩子：新进程健康后、停旧进程前调用一次。
///
/// 调用方可以用它把旧进程标记为「不再接新请求」（例如排空 in-flight）；
/// 钩子**不负责停进程**——停进程由 `drain_and_stop` 在 `drain_ms` 宽限后执行。
pub type DrainHook = async (PluginProcess) -> Unit

///|
/// drain 宽限：`<= 0` 视为不等待（立即切流量，兼容旧行为）。
pub fn drain_grace_ms(drain_ms : Int32) -> Int32 {
  if drain_ms < 0 {
    0
  } else {
    drain_ms
  }
}

///|
/// 默认 drain：等 `drain_ms` 宽限后停旧进程（停失败不抛错）。
pub async fn default_drain(
  proc : PluginProcess,
  drain_ms~ : Int32 = 0,
) -> Unit {
  let grace = drain_grace_ms(drain_ms)
  if grace > 0 {
    @async.sleep(grace)
  }
  proc.stop() catch {
    _ => ()
  }
}

///|
/// 调用 drain 钩子：钩子失败不影响切流量。
///
/// 抽成 `noraise` 是 MoonBit 的约定：对函数值的调用会带来未检查的
/// `Error` 效果，只有在本函数内 `catch` 才能中和（`executor.mbt` 的
/// `emit_audit` 同形态），否则会污染 `reload_plugin` 的 `SupervisorError`
/// 效果。
async fn invoke_drain_hook(
  drain : DrainHook?,
  previous : PluginProcess,
) -> Unit noraise {
  match drain {
    Some(hook) => hook(previous) catch {
      _ => ()
    }
    None => ()
  }
}

///|
/// 切流量：先调 drain 钩子，再等宽限窗口，最后停旧进程。
///
/// `old` 为 None（首次加载，没有旧进程）时无操作。
///
/// 标 `noraise`：内部全部是 best-effort 操作（钩子失败、停进程失败
/// 都不向外抛），调用方可以放心在任何上下文里直接调。
pub async fn drain_and_stop(
  old : PluginProcess?,
  drain_ms~ : Int32 = 0,
  drain~ : DrainHook? = None,
) -> Unit noraise {
  match old {
    Some(previous) => {
      invoke_drain_hook(drain, previous)
      default_drain(previous, drain_ms~) catch {
        _ => ()
      }
    }
    None => ()
  }
}

///|
/// blue-green 重载：先起新进程并自检，健康后 drain 旧进程再停掉。
///
/// 返回新的 `PluginProcess`；旧进程在返回前已经 drain 完并停掉。
/// 新进程启动失败时保留旧进程（调用方可以继续用），并抛错。
///
/// `drain_ms` 是旧进程的收尾宽限（默认 0 = 立即停，旧行为）；`drain`
/// 是可选的切流钩子，用来通知旧进程「不再接新请求」。
pub async fn reload_plugin(
  group : @async.TaskGroup[Unit],
  db : @storage.Db,
  manifest : Manifest,
  data_dir : String,
  config : Json,
  old : PluginProcess?,
  services~ : HostServices? = None,
  drain_ms~ : Int32 = 0,
  drain~ : DrainHook? = None,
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
  // 切流量：先 drain 旧进程（钩子 → 宽限 → 停）
  drain_and_stop(old, drain_ms~, drain~)
  // 新进程登记进 live_plugins（卸载 / 停止入口可按 id 拿到它）
  live_plugins[manifest.id()] = new_proc
  set_plugin_status(db, manifest.id(), Active) catch {
    _ => ()
  }
  new_proc
}
