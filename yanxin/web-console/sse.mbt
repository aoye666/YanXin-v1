///|
/// SSE 订阅中心：按 channel 维护订阅者 id 与每个订阅者的异步队列。
///
/// 真正的 HTTP 流式写出在 server 层；这里只做纯逻辑与入队，便于单元测试。
/// `publish` 的返回值仍保留「每个订阅者一条格式化文本」的旧语义，同时把
/// 同一帧塞进已 attach 的实时队列——生产 SSE 连接靠它收事件。
pub struct SseHub {
  subscribers : Map[String, Array[String]]
  queues : Map[String, Map[String, @aqueue.Queue[String]]]
  mut next_id : Int32
}

///|
pub fn SseHub::new() -> SseHub {
  { subscribers: Map([]), queues: Map([]), next_id: 1, }
}

///|
/// 每个数据目录一个事件中心（控制台内单进程；测试按临时目录隔离）。
let sse_hubs : Map[String, SseHub] = Map([])

///|
pub fn sse_hub_for(data_dir : String) -> SseHub {
  match sse_hubs.get(data_dir) {
    Some(hub) => hub
    None => {
      let hub = SseHub::new()
      sse_hubs[data_dir] = hub
      hub
    }
  }
}

///|
pub fn SseHub::subscribe(self : SseHub, channel : String) -> String {
  let id = "sse-" + self.next_id.to_string()
  self.next_id = self.next_id + 1
  match self.subscribers.get(channel) {
    Some(items) => items.push(id)
    None => self.subscribers[channel] = [id]
  }
  id
}

///|
/// 把一个订阅者 id 绑定到实时队列（SSE 连接调用）。
pub fn SseHub::attach(
  self : SseHub,
  channel : String,
  id : String,
  queue : @aqueue.Queue[String],
) -> Unit {
  match self.queues.get(channel) {
    Some(inner) => inner[id] = queue
    None => self.queues[channel] = Map([(id, queue)])
  }
}

///|
/// 解除订阅者与队列的绑定（SSE 连接断开时调用）。
pub fn SseHub::detach(self : SseHub, channel : String, id : String) -> Unit {
  match self.queues.get(channel) {
    Some(inner) => inner.remove(id)
    None => ()
  }
}

///|
pub fn SseHub::unsubscribe(
  self : SseHub,
  channel : String,
  id : String,
) -> Unit {
  match self.subscribers.get(channel) {
    Some(items) => {
      let next : Array[String] = []
      for item in items {
        if item != id {
          next.push(item)
        }
      }
      self.subscribers[channel] = next
    }
    None => ()
  }
}

///|
pub fn SseHub::subscriber_count(self : SseHub, channel : String) -> Int32 {
  match self.subscribers.get(channel) {
    Some(items) => items.length()
    None => 0
  }
}

///|
/// 格式化一条 SSE 消息。
pub fn format_sse(event : String, data : Json) -> String {
  "event: " + event + "\ndata: " + data.stringify() + "\n\n"
}

///|
/// 发布事件：返回每个订阅者应写出的 SSE 文本，同时投递到实时队列。
pub fn SseHub::publish(
  self : SseHub,
  channel : String,
  event : String,
  data : Json,
) -> Array[String] {
  let lines : Array[String] = []
  match self.subscribers.get(channel) {
    Some(items) => {
      let frame = format_sse(event, data)
      match self.queues.get(channel) {
        Some(inner) =>
          for id in items {
            match inner.get(id) {
              Some(queue) =>
                ignore(
                  queue.try_put(frame) catch {
                    _ => false
                  },
                )
              None => ()
            }
          }
        None => ()
      }
      for _id in items {
        lines.push(frame)
      }
    }
    None => ()
  }
  lines
}

///|
/// 任务事件：同时发到全局 `tasks` 与按 id 的 `tasks:<id>` 频道。
pub fn publish_task_event(
  app : ConsoleApp,
  task_id : String,
  state : String,
) -> Unit {
  let hub = sse_hub_for(app.data_dir)
  let data = Json::object({
    "task_id": Json::string(task_id),
    "state": Json::string(state),
    "at_ms": Json::number(@env.now().to_double()),
  })
  ignore(hub.publish("tasks", "task", data))
  if task_id != "" {
    ignore(hub.publish("tasks:" + task_id, "task", data))
  }
}

///|
/// 对话事件：发到全局 `chat` 与按会话的 `chat:<session_id>` 频道。
pub fn publish_chat_event(
  data_dir : String,
  session_id : String,
  kind : String,
  data : Json,
) -> Unit {
  let hub = sse_hub_for(data_dir)
  let payload = Json::object({
    "session_id": Json::string(session_id),
    "kind": Json::string(kind),
    "data": data,
    "at_ms": Json::number(@env.now().to_double()),
  })
  ignore(hub.publish("chat", kind, payload))
  if session_id != "" {
    ignore(hub.publish("chat:" + session_id, kind, payload))
  }
}

///|
/// `/api/events/...` 路径 → 事件频道。
pub fn sse_channel_for_path(path : String) -> String {
  let clean = match path.find("?") {
    Some(index) => path[:index].to_owned()
    None => path
  }
  if clean.has_prefix("/api/events/tasks/") {
    let task_id = clean[18:].to_owned()
    if task_id != "" {
      return "tasks:" + task_id
    }
    return "tasks"
  }
  if clean.has_prefix("/api/events/chat/") {
    let session_id = clean[17:].to_owned()
    if session_id != "" {
      return "chat:" + session_id
    }
    return "chat"
  }
  "logs"
}
