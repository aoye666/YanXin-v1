///|
/// 适配器运行状态。
pub(all) enum AdapterStatus {
  Starting
  Running
  Reconnecting
  Degraded
  Stopped
}

///|
pub fn AdapterStatus::to_string(self : AdapterStatus) -> String {
  match self {
    Starting => "starting"
    Running => "running"
    Reconnecting => "reconnecting"
    Degraded => "degraded"
    Stopped => "stopped"
  }
}

///|
/// 单个账号的运行状态。
pub struct AdapterRuntime {
  account_id : String
  mut status : AdapterStatus
  mut attempts : Int32
  mut last_error : String
  mut last_message_ms : Double
}

///|
/// 事件回调：网关收到并解析出消息后调用（生产环境发 IPC 给 core）。
pub type EventSink = async (MessageEvent) -> Unit

///|
/// 网关：多账号连接管理 + 重连退避 + 动作下行分派（C1/C2/C3/C7/C8）。
pub struct Gateway {
  accounts : Array[ChannelAccount]
  router : Router
  runtimes : Map[String, AdapterRuntime]
  adapters : Map[String, &ChannelAdapter]
  sink : EventSink
  audit : @audit.AuditLog
  writes : WriteQueue
  bridge : CoreBridge?
  registry : AccountRegistry?
  /// 运行时注入的鉴权 token（来自 vault，不写进账号配置），供 op 2 / op 6 使用。
  token : String
  backoff_base_ms : Int32
  max_backoff_ms : Int32
  max_attempts : Int32
}

///|
pub fn Gateway::new(
  accounts : Array[ChannelAccount],
  router : Router,
  sink : EventSink,
  audit~ : @audit.AuditLog,
  backoff_base_ms~ : Int32 = 1000,
  max_backoff_ms~ : Int32 = 60_000,
  /// C8：连续失败 3 次才标记 degraded；0 表示不限次。
  max_attempts~ : Int32 = 3,
  bridge~ : CoreBridge? = None,
  registry~ : AccountRegistry? = None,
  adapters~ : Map[String, &ChannelAdapter]? = None,
  token~ : String = "",
) -> Gateway {
  let runtimes : Map[String, AdapterRuntime] = Map([])
  let adapters : Map[String, &ChannelAdapter] = match adapters {
    Some(custom) => custom
    None => {
      let built : Map[String, &ChannelAdapter] = Map([])
      for account in accounts {
        built[account.id] = adapter_for(account.protocol)
      }
      built
    }
  }
  for account in accounts {
    runtimes[account.id] = {
      account_id: account.id,
      status: Starting,
      attempts: 0,
      last_error: "",
      last_message_ms: 0.0,
    }
  }
  {
    accounts,
    router,
    runtimes,
    adapters,
    sink,
    audit,
    writes: WriteQueue::new(),
    bridge,
    registry,
    token,
    backoff_base_ms,
    max_backoff_ms,
    max_attempts,
  }
}

///|
pub fn Gateway::status_of(self : Gateway, account_id : String) -> String {
  match self.runtimes.get(account_id) {
    Some(runtime) => runtime.status.to_string()
    None => "unknown"
  }
}

///|
pub fn Gateway::attempts_of(self : Gateway, account_id : String) -> Int32 {
  match self.runtimes.get(account_id) {
    Some(runtime) => runtime.attempts
    None => 0
  }
}

///|
pub fn Gateway::last_error_of(self : Gateway, account_id : String) -> String {
  match self.runtimes.get(account_id) {
    Some(runtime) => runtime.last_error
    None => ""
  }
}

///|
/// 查询账号能力矩阵（C7）：注册表落库值优先，否则取适配器声明值。
pub fn Gateway::capability_of(
  self : Gateway,
  account_id : String,
) -> CapabilityMatrix? {
  match self.registry {
    Some(registry) => {
      let stored = registry.capability_of(account_id) catch { _ => None }
      match stored {
        Some(value) => Some(value)
        None => self.adapter_capability(account_id)
      }
    }
    None => self.adapter_capability(account_id)
  }
}

///|
fn Gateway::adapter_capability(
  self : Gateway,
  account_id : String,
) -> CapabilityMatrix? {
  match self.adapters.get(account_id) {
    Some(adapter) => Some(ChannelAdapter::capability(adapter))
    None => None
  }
}

///|
/// 把一条统一动作入写队列（C2）；返回 false 表示队列满。
pub fn Gateway::enqueue_action(
  self : Gateway,
  account_id : String,
  action : BotAction,
  event~ : String = "action/send",
) -> Bool {
  self.writes.enqueue(DownlinkAction::{ account_id, action, event })
}

///|
/// 写队列统计（入队 / 分派 / 失败）。
pub fn Gateway::write_stats(self : Gateway) -> Json {
  self.writes.stats()
}

///|
/// 启动所有启用账号的连接协程 + 写队列协程 + IPC 动作下行协程。
pub async fn Gateway::run(
  self : Gateway,
  group : @async.TaskGroup[Unit],
) -> Unit {
  for account in self.accounts {
    if account.enabled {
      group.spawn_bg(no_wait=true, () => self.run_account(account))
    }
  }
  group.spawn_bg(no_wait=true, () => self.run_write_loop())
  match self.bridge {
    Some(_) => group.spawn_bg(no_wait=true, () => self.run_downlink())
    None => ()
  }
}

///|
/// 单账号连接循环：连接 → 读消息 → 断开 → 退避重连。
/// 连续失败到 `max_attempts` 才标记 Degraded（C8），单账号故障不影响其他账号。
async fn Gateway::run_account(self : Gateway, account : ChannelAccount) -> Unit {
  let runtime = match self.runtimes.get(account.id) {
    Some(value) => value
    None => return
  }
  let adapter = match self.adapters.get(account.id) {
    Some(value) => value
    None => return
  }
  let mut backoff = self.backoff_base_ms
  for ;; {
    runtime.status = Starting
    let connected = ChannelAdapter::start(
      adapter,
      account,
      self.sink,
      self.audit,
      self.token,
    )
    // C7：适配器声明的能力落库，WebUI 读到的就是该账号真实能力。
    match self.registry {
      Some(registry) =>
        registry.save_capability(
          account.id,
          ChannelAdapter::capability(adapter),
        ) catch {
          _ => ()
        }
      None => ()
    }
    let adapter_error = ChannelAdapter::last_error(adapter)
    runtime.last_error = adapter_error
    runtime.status = Reconnecting
    if connected {
      runtime.attempts = 0
      runtime.last_message_ms = @env.now().to_double()
      backoff = self.backoff_base_ms
    } else {
      runtime.attempts = runtime.attempts + 1
      if self.max_attempts > 0 && runtime.attempts >= self.max_attempts {
        runtime.status = Degraded
        return
      }
    }
    @async.sleep(backoff)
    backoff = if backoff * 2 > self.max_backoff_ms {
      self.max_backoff_ms
    } else {
      backoff * 2
    }
  }
}

///|
/// 动作下行分派：消费 core 的 `action/send` / `action/recall` / `action/group_admin`
/// 事件，入写队列（C2）。
async fn Gateway::run_downlink(self : Gateway) -> Unit {
  let bridge = match self.bridge {
    Some(value) => value
    None => return
  }
  for ;; {
    let incoming = bridge.next_action(timeout_ms=500)
    match incoming {
      Some((event, data)) => {
        let parsed = parse_downlink(event, data) catch {
          _ => None
        }
        match parsed {
          Some((account_id, action)) => {
            let accepted = self.enqueue_action(account_id, action, event=event)
            if !accepted {
              self.audit_action_failure(account_id, event, "写队列已满")
            }
          }
          None => self.audit_action_failure("", event, "动作 JSON 非法")
        }
      }
      None => @async.sleep(50)
    }
  }
}

///|
/// 写队列消费者：按账号适配器逐条编码并发送到连接（C2）。
async fn Gateway::run_write_loop(self : Gateway) -> Unit {
  for ;; {
    let item = self.writes.take()
    self.deliver_action(item)
  }
}

///|
/// 单条动作的编码 + 能力判定 + 发送。
async fn Gateway::deliver_action(self : Gateway, item : DownlinkAction) -> Unit {
  let adapter = match self.adapters.get(item.account_id) {
    Some(value) => value
    None => {
      self.writes.mark_failed()
      self.audit_action_failure(item.account_id, item.event, "未知账号")
      return
    }
  }
  let level = ChannelAdapter::capability(adapter).support_for_action(item.action)
  if level is Unsupported {
    self.writes.mark_failed()
    self.audit_action_failure(item.account_id, item.event, "能力不支持")
    return
  }
  ChannelAdapter::send(adapter, item.action) catch {
    _ => {
      self.writes.mark_failed()
      self.audit_action_failure(item.account_id, item.event, "发送失败")
      return
    }
  }
  self.writes.mark_dispatched()
}

///|
/// 动作下行失败写审计，绝不静默丢弃。
async fn Gateway::audit_action_failure(
  self : Gateway,
  account_id : String,
  event : String,
  reason : String,
) -> Unit {
  @audit.AuditLog::append(
    self.audit,
    Json::object({
      "event": Json::string("channel.action_failed"),
      "account_id": Json::string(account_id),
      "action_event": Json::string(event),
      "reason": Json::string(reason),
      "at_ms": Json::number(@env.now().to_double()),
    }),
  ) catch {
    _ => ()
  }
}
