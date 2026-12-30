///|
/// 动作下行队列（C2）：core 的 `action/send` 等事件先入队，
/// 由每个账号独立的写循环按能力矩阵编码后发到连接，避免并发写同一个 WebSocket。

///|
/// 一条待发往指定账号的动作。
pub struct DownlinkAction {
  account_id : String
  action : BotAction
  event : String
}

///|
pub fn DownlinkAction::new(
  account_id : String,
  action : BotAction,
  event~ : String = "action/send",
) -> DownlinkAction {
  { account_id, action, event, }
}

///|
/// 有界写队列：满时丢弃最新动作并记 failed，不拖垮上行读循环。
pub struct WriteQueue {
  queue : @aqueue.Queue[DownlinkAction]
  capacity : Int32
  mut enqueued : Int32
  mut dispatched : Int32
  mut failed : Int32
}

///|
pub fn WriteQueue::new(capacity~ : Int32 = 256) -> WriteQueue {
  {
    queue: @aqueue.Queue(kind=@aqueue.Kind::Blocking(capacity)),
    capacity,
    enqueued: 0,
    dispatched: 0,
    failed: 0,
  }
}

///|
/// 入队一条动作；队列满返回 false 并计数，调用方可写审计。
pub fn WriteQueue::enqueue(self : WriteQueue, item : DownlinkAction) -> Bool {
  let accepted = self.queue.try_put(item) catch { _ => false }
  if accepted {
    self.enqueued = self.enqueued + 1
  } else {
    self.failed = self.failed + 1
  }
  accepted
}

///|
/// 取一条动作；队列已关闭或为空返回 None。
pub fn WriteQueue::next(self : WriteQueue) -> DownlinkAction? {
  self.queue.try_get() catch { _ => None }
}

///|
/// 阻塞等待一条动作（`aqueue.Queue::get` 直接返回元素，无 Option 包装）。
pub async fn WriteQueue::take(self : WriteQueue) -> DownlinkAction {
  self.queue.get()
}

///|
/// 关闭队列（唤醒等待中的消费者）。
pub fn WriteQueue::close(self : WriteQueue) -> Unit {
  self.queue.close()
}

///|
/// 记一次成功分派。
pub fn WriteQueue::mark_dispatched(self : WriteQueue) -> Unit {
  self.dispatched = self.dispatched + 1
}

///|
/// 记一次分派失败（能力不支持 / 编码失败 / 连接断开）。
pub fn WriteQueue::mark_failed(self : WriteQueue) -> Unit {
  self.failed = self.failed + 1
}

///|
pub fn WriteQueue::stats(self : WriteQueue) -> Json {
  Json::object({
    "capacity": Json::number(self.capacity.to_double()),
    "enqueued": Json::number(self.enqueued.to_double()),
    "dispatched": Json::number(self.dispatched.to_double()),
    "failed": Json::number(self.failed.to_double()),
  })
}

///|
/// 解析 core 下发的 IPC 事件为账号 + 统一动作（C2）。
///
/// 接受两种形状：
/// - `{"account_id":"acc-1","action":"send_message","scene":"private",...}`
/// - `{"account_id":"acc-1","action":{"action":"send_message",...}}`
/// 另外 `action/send` 允许直接给 `segments` 作为 `send_message` 的简写。
pub fn parse_downlink(
  event : String,
  data : Json,
) -> (String, BotAction)? raise ChannelError {
  let account_id = json_string(data, "account_id")
  if account_id == "" {
    return None
  }
  let action_json = match data {
    Object(map) =>
      match map.get("action") {
        Some(value) =>
          match value {
            Object(_) => value
            _ => data
          }
        None => data
      }
    _ => data
  }
  // 简写：action/send + segments 时补齐 send_message 必需字段。
  let normalized = if event == "action/send" &&
    json_string(action_json, "action") == "" {
    match action_json {
      Object(map) => {
        let fields = map
        fields["action"] = Json::string("send_message")
        Json::object(fields)
      }
      _ => action_json
    }
  } else {
    action_json
  }
  let action = BotAction::from_json(normalized) catch {
    _ => return None
  }
  Some((account_id, action))
}

///|
/// 从 IPC 事件名映射到 BotAction 的 kind，供审计与能力判定。
pub fn downlink_kind(event : String) -> String {
  match event {
    "action/send" => "send_message"
    "action/recall" => "recall"
    "action/group_admin" => "group_admin"
    _ => ""
  }
}
