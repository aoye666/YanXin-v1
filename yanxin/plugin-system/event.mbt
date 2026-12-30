///|
/// 事件订阅与推送（`event/dispatch` 的订阅注册与调用方）。
///
/// 核心在 `plugin/init` 之后按 manifest 的 `capabilities` 与 `config.events`
/// 注册订阅；事件到来时 `publish_event` 查订阅表，对运行中的插件逐个发
/// `event/dispatch`。每次发送都经过 `PluginProcess::call` 的
/// `check_rpc_permission`，所以没有 `event` 能力的插件不可能收到事件；
/// 单个插件失败只记进 `EventDispatchReport.failed`，不影响其它订阅者。
pub struct EventBus {
  /// event 名（或 `"*"` 通配）→ 订阅的 plugin id 列表
  subscribers : Map[String, Array[String]]
}

///|
pub fn EventBus::new() -> EventBus {
  { subscribers: Map([]), }
}

///|
/// 注册一个插件对某事件的订阅（需 `event` 能力；重复订阅幂等）。
pub fn EventBus::subscribe(
  self : EventBus,
  manifest : Manifest,
  event : String,
) -> Unit raise PermissionError {
  require_capability(manifest, "event")
  guard event != "" else { raise permission_error("事件名不能为空") }
  let plugin_id = manifest.id()
  let list = match self.subscribers.get(event) {
    Some(value) => value
    None => {
      let created : Array[String] = []
      self.subscribers[event] = created
      created
    }
  }
  if !list.contains(plugin_id) {
    list.push(plugin_id)
  }
}

///|
/// 批量注册一个插件的事件订阅。
pub fn EventBus::subscribe_many(
  self : EventBus,
  manifest : Manifest,
  events : Array[String],
) -> Unit raise PermissionError {
  for event in events {
    self.subscribe(manifest, event)
  }
}

///|
/// 取消一个插件对某事件的订阅。
pub fn EventBus::unsubscribe(
  self : EventBus,
  plugin_id : String,
  event : String,
) -> Unit {
  match self.subscribers.get(event) {
    Some(list) => {
      let kept : Array[String] = []
      for item in list {
        if item != plugin_id {
          kept.push(item)
        }
      }
      if kept.length() == 0 {
        self.subscribers.remove(event)
      } else {
        self.subscribers[event] = kept
      }
    }
    None => ()
  }
}

///|
/// 插件卸载时清除它的全部订阅。
pub fn EventBus::unsubscribe_plugin(
  self : EventBus,
  plugin_id : String,
) -> Unit {
  // 先收集要删的 key，避免迭代中改 Map
  let keys : Array[String] = []
  for event, list in self.subscribers {
    for item in list {
      if item == plugin_id {
        keys.push(event)
        break
      }
    }
  }
  for key in keys {
    self.unsubscribe(plugin_id, key)
  }
}

///|
/// 查某事件的订阅者（含 `"*"` 通配，去重，按注册顺序）。
pub fn EventBus::subscribers(
  self : EventBus,
  event : String,
) -> Array[String] {
  let out : Array[String] = []
  let groups : Array[Array[String]] = []
  match self.subscribers.get(event) {
    Some(list) => groups.push(list)
    None => ()
  }
  if event != "*" {
    match self.subscribers.get("*") {
      Some(list) => groups.push(list)
      None => ()
    }
  }
  for group in groups {
    for plugin_id in group {
      if !out.contains(plugin_id) {
        out.push(plugin_id)
      }
    }
  }
  out
}

///|
/// 订阅条目总数（同一插件订阅 N 个事件算 N 条，用于诊断）。
pub fn EventBus::count(self : EventBus) -> Int32 {
  let mut total = 0
  for _event, list in self.subscribers {
    total = total + list.length()
  }
  total
}

///|
/// 一次事件推送的结果：`delivered` 是成功的插件 id，`failed` 是 `(plugin_id, 原因)`。
pub struct EventDispatchReport {
  delivered : Array[String]
  failed : Array[(String, String)]
}

///|
pub fn EventDispatchReport::delivered(self : EventDispatchReport) -> Array[String] {
  self.delivered
}

///|
pub fn EventDispatchReport::failed(self : EventDispatchReport) -> Array[(String, String)] {
  self.failed
}

///|
/// 把事件推送给订阅表中的插件（进程由调用方提供，便于测试与隔离）。
pub async fn dispatch_event_to(
  bus : EventBus,
  procs : Map[String, PluginProcess],
  event : String,
  data : Json,
  logger~ : @log.Logger? = None,
) -> EventDispatchReport {
  let delivered : Array[String] = []
  let failed : Array[(String, String)] = []
  for plugin_id in bus.subscribers(event) {
    let proc = match procs.get(plugin_id) {
      Some(value) => value
      None => {
        failed.push((plugin_id, "插件未运行"))
        log_dispatch_failure(logger, plugin_id, event, "插件未运行")
        continue
      }
    }
    let ok = try {
      dispatch_event(proc, event, data)
      true
    } catch {
      PluginProcessError::PluginProcessError(message~) => {
        failed.push((plugin_id, message))
        log_dispatch_failure(logger, plugin_id, event, message)
        false
      }
      PluginProcessError::PermissionDenied(message~) => {
        failed.push((plugin_id, message))
        log_dispatch_failure(logger, plugin_id, event, message)
        false
      }
      _ => {
        failed.push((plugin_id, "event/dispatch 失败"))
        log_dispatch_failure(logger, plugin_id, event, "event/dispatch 失败")
        false
      }
    }
    if ok {
      delivered.push(plugin_id)
    }
  }
  { delivered, failed, }
}

///|
/// 生产入口：向订阅了 `event`（或 `"*"`）的运行中插件推送事件。
///
/// 运行中进程取自 `supervisor.mbt` 的 `live_plugins_snapshot()`。
pub async fn publish_event(
  bus : EventBus,
  event : String,
  data : Json,
  logger~ : @log.Logger? = None,
) -> EventDispatchReport {
  dispatch_event_to(bus, live_plugins_snapshot(), event, data, logger=logger)
}

///|
/// 推送失败留痕：带 `plugin_id` 前缀，不记事件正文。
async fn log_dispatch_failure(
  logger : @log.Logger?,
  plugin_id : String,
  event : String,
  reason : String,
) -> Unit noraise {
  match logger {
    Some(value) => {
      let record = @log.LogRecord::new(
        level=@log.Warn,
        module_name="plugin",
        message="[\{plugin_id}] event/dispatch 失败：\{event}：\{reason}",
        category="event",
        plugin_id~,
        event="event/dispatch",
      )
      value.write(record) catch {
        _ => ()
      }
    }
    None => ()
  }
}
