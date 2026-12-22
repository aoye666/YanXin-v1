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
/// 网关：多账号连接管理 + 重连退避。
pub struct Gateway {
  accounts : Array[ChannelAccount]
  router : Router
  runtimes : Map[String, AdapterRuntime]
  sink : EventSink
  audit : @audit.AuditLog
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
  max_attempts~ : Int32 = 0,
) -> Gateway {
  let runtimes : Map[String, AdapterRuntime] = Map([])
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
    sink,
    audit,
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
/// 解析一条原始 payload（按账号协议）。
fn parse_for_protocol(
  protocol : String,
  payload : String,
  account_id : String,
) -> MessageEvent? {
  match protocol {
    "milky" => milky_parse_event(payload, account_id)
    "onebot11" => onebot11_parse_event(payload, account_id)
    "qq-official" => qqofficial_parse_event(payload, account_id)
    _ => None
  }
}

///|
/// 启动所有启用账号的连接协程。
pub async fn Gateway::run(
  self : Gateway,
  group : @async.TaskGroup[Unit],
) -> Unit {
  for account in self.accounts {
    if account.enabled {
      group.spawn_bg(no_wait=true, () => self.run_account(account))
    }
  }
}

///|
/// 单账号连接循环：连接 → 读消息 → 断开 → 退避重连。
async fn Gateway::run_account(self : Gateway, account : ChannelAccount) -> Unit {
  let runtime = match self.runtimes.get(account.id) {
    Some(value) => value
    None => return
  }
  let mut backoff = self.backoff_base_ms
  for ;; {
    runtime.status = Starting
    let outcome = try {
      let _ = self.connect_and_read(account, runtime) catch {
        _ => runtime.last_error = "连接失败"
      }
      "closed"
    } catch {
      _ => "error"
    }
    runtime.status = Reconnecting
    if outcome == "error" {
      runtime.last_error = "连接断开"
    }
    runtime.attempts = runtime.attempts + 1
    if self.max_attempts > 0 && runtime.attempts >= self.max_attempts {
      runtime.status = Degraded
      return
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
/// 连接一个账号并阻塞读消息，直到连接断开。
async fn Gateway::connect_and_read(
  self : Gateway,
  account : ChannelAccount,
  runtime : AdapterRuntime,
) -> Unit raise ChannelError {
  let url = match account.protocol {
    "milky" => account.endpoint + "/event"
    _ => account.endpoint
  }
  let ws = @websocket.connect(url) catch {
    _ => raise channel_error("连接失败：\{url}")
  }
  defer ws.close()
  runtime.status = Running
  runtime.last_error = ""
  for ;; {
    let message = ws.recv() catch { _ => return }
    let text = message.read_all().text() catch { _ => return }
    if text == "" {
      continue
    }
    let event = parse_for_protocol(account.protocol, text, account.id)
    match event {
      Some(value) => {
        runtime.last_message_ms = @env.now().to_double()
        (self.sink)(value) catch {
          _ => ()
        }
      }
      None => {
        // 解析失败不能静默丢：写审计（含原始载荷预览与账号/协议），
        // 同时留下 last_error，状态查询能看到这个账号出过解析错误。
        runtime.last_error = "消息解析失败"
        let preview = if text.length() > 500 {
          text[:500].to_owned()
        } else {
          text
        }
        @audit.AuditLog::append(
          self.audit,
          Json::object({
            "event": Json::string("channel.parse_failed"),
            "account_id": Json::string(account.id),
            "protocol": Json::string(account.protocol),
            "raw_preview": Json::string(preview),
            "raw_chars": Json::number(text.length().to_double()),
            "at_ms": Json::number(@env.now().to_double()),
          }),
        ) catch {
          _ => ()
        }
      }
    }
  }
}
