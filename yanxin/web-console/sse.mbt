///|
/// 简易 SSE 订阅中心：按 channel 维护订阅者 id 列表。
///
/// 真正的 HTTP 流式写出在 server 层；这里只做纯逻辑，便于单元测试。
pub struct SseHub {
  subscribers : Map[String, Array[String]]
  mut next_id : Int32
}

///|
pub fn SseHub::new() -> SseHub {
  { subscribers: Map([]), next_id: 1, }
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
/// 发布事件，返回每个订阅者应写出的 SSE 文本。
pub fn SseHub::publish(
  self : SseHub,
  channel : String,
  event : String,
  data : Json,
) -> Array[String] {
  let lines : Array[String] = []
  match self.subscribers.get(channel) {
    Some(items) =>
      for _id in items {
        lines.push(format_sse(event, data))
      }
    None => ()
  }
  lines
}
