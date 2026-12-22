// ── MilkyBot 事件框架（MoonBit）──────────────────────────────────────
//
// 对齐 `milky-python-sdk` 的 `milky/bot.py`：
//   · `on(event_type, handler)`：任意事件；
//   · `on_message(scene, handler)`：消息（可选 friend/group 过滤）；
//   · `on_mention(handler)`：被 @ 时；
//   · `on_command(command, handler, prefix)`：命令；
//   · `reply(event, text, at_sender)`：按场景回复（自动 @ 发送者）；
//   · `start()`：连接事件流并分发。
//
// MoonBit 没有装饰器，注册函数就是方法调用；handler 是 async 闭包。

///|
pub type EventHandler = async (MilkyEvent) -> Unit

///|
pub type CommandHandler = async (MilkyEvent, String) -> Unit

///|
/// 消息事件过滤 + handler。
pub(all) struct MessageHandler {
  scene : String
  handler : EventHandler
}

///|
/// 命令处理器。
pub(all) struct CommandEntry {
  command : String
  prefix : String
  handler : CommandHandler
}

///|
pub struct MilkyBot {
  client : MilkyClient
  mut self_id : String
  handlers : Map[String, Array[EventHandler]]
  message_handlers : Array[MessageHandler]
  mention_handlers : Array[EventHandler]
  command_handlers : Array[CommandEntry]
}

///|
pub fn MilkyBot::new(
  base_url : String,
  access_token~ : String = "",
  self_id~ : String = "",
  timeout_ms~ : Int32 = 30_000,
) -> MilkyBot {
  {
    client: MilkyClient::new(base_url, access_token~, timeout_ms~),
    self_id,
    handlers: Map([]),
    message_handlers: [],
    mention_handlers: [],
    command_handlers: [],
  }
}

///|
pub fn MilkyBot::client(self : MilkyBot) -> MilkyClient {
  self.client
}

///|
pub fn MilkyBot::on(
  self : MilkyBot,
  event_type : EventType,
  handler : EventHandler,
) -> Unit {
  let key = event_type.to_string()
  match self.handlers.get(key) {
    Some(list) => list.push(handler)
    None => self.handlers[key] = [handler]
  }
}

///|
pub fn MilkyBot::on_message(
  self : MilkyBot,
  handler : EventHandler,
  scene~ : String = "",
) -> Unit {
  self.message_handlers.push({ scene, handler, })
}

///|
pub fn MilkyBot::on_mention(self : MilkyBot, handler : EventHandler) -> Unit {
  self.mention_handlers.push(handler)
}

///|
pub fn MilkyBot::on_command(
  self : MilkyBot,
  command : String,
  handler : CommandHandler,
  prefix~ : String = "/",
) -> Unit {
  self.command_handlers.push({ command, prefix, handler, })
}

///|
/// 事件里是否 @ 自己 / @全体。
pub fn MilkyBot::is_mentioned(self : MilkyBot, event : MilkyEvent) -> Bool {
  match event.message() {
    Some(message) =>
      for segment in IncomingMessage::segments(message) {
        match segment {
          MentionAll => return true
          Mention(user_id) => if user_id == self.self_id { return true }
          _ => ()
        }
      }
    None => ()
  }
  false
}

///|
/// 消息文本（等价 Python `_get_text`）。
pub fn MilkyBot::message_text(event : MilkyEvent) -> String {
  match event.message() {
    Some(message) => message2text(IncomingMessage::segments(message))
    None => ""
  }
}

///|
/// 分发一个事件给所有匹配的 handler。
pub async fn MilkyBot::dispatch(self : MilkyBot, event : MilkyEvent) -> Unit {
  let key = event.event_type.to_string()
  match self.handlers.get(key) {
    Some(list) =>
      for handler in list {
        handler(event) catch {
          _ => ()
        }
      }
    None => ()
  }
  match event.message() {
    Some(message) => {
      let scene = IncomingMessage::scene(message).to_string()
      for entry in self.message_handlers {
        if entry.scene == "" || entry.scene == scene {
          (entry.handler)(event)
        }
      }
      if self.is_mentioned(event) {
        for handler in self.mention_handlers {
          handler(event)
        }
      }
      let text = message2text(IncomingMessage::segments(message))
      for entry in self.command_handlers {
        let full = entry.prefix + entry.command
        if text == full {
          (entry.handler)(event, "")
        } else if text.has_prefix(full) {
          let rest : String = text[full.length():].to_owned().trim().to_owned()
          (entry.handler)(event, rest)
        }
      }
    }
    None => ()
  }
}

///|
/// 连接事件流并持续分发（等价 Python `bot.startup()`）。
pub async fn MilkyBot::start(self : MilkyBot) -> Unit raise MilkyError {
  self.client.events_ws(async fn(payload) {
    match MilkyEvent::parse(payload) {
      Some(event) => self.dispatch(event)
      None => ()
    }
  })
}

///|
/// 回复一条消息（等价 Python `bot.reply`）：群聊默认 @ 发送者。
pub async fn MilkyBot::reply(
  self : MilkyBot,
  event : MilkyEvent,
  text : String,
  at_sender~ : Bool = true,
) -> Unit raise MilkyError {
  match event.message() {
    None => ()
    Some(message) => {
      let scene = IncomingMessage::scene(message).to_string()
      let segments : Array[OutgoingSegment] = []
      if scene == "group" && at_sender {
        segments.push(
          OutgoingSegment::Mention(IncomingMessage::sender_id(message)),
        )
        segments.push(OutgoingSegment::Text(" " + text))
      } else {
        segments.push(OutgoingSegment::Text(text))
      }
      // 与 Python 一致：只回群聊与好友私聊，临时会话（temp）不发。
      if scene == "group" {
        let _ = self.client.send_group_message(
          IncomingMessage::peer_id(message),
          segments,
        )
      } else if scene == "friend" {
        let _ = self.client.send_private_message(
          IncomingMessage::sender_id(message),
          segments,
        )
      } else {
        ()
      }
    }
  }
}

// ── IncomingMessage 访问器（补齐 Python 模型的属性）───────────────────

///|
pub fn IncomingMessage::scene(self : IncomingMessage) -> MessageScene {
  match self {
    FriendMsg(message) => message.message_scene
    GroupMsg(message) => message.message_scene
    TempMsg(message) => message.message_scene
  }
}

///|
pub fn IncomingMessage::peer_id(self : IncomingMessage) -> String {
  match self {
    FriendMsg(message) => message.peer_id
    GroupMsg(message) => message.peer_id
    TempMsg(message) => message.peer_id
  }
}

///|
pub fn IncomingMessage::sender_id(self : IncomingMessage) -> String {
  match self {
    FriendMsg(message) => message.sender_id
    GroupMsg(message) => message.sender_id
    TempMsg(message) => message.sender_id
  }
}

///|
pub fn IncomingMessage::segments(
  self : IncomingMessage,
) -> Array[IncomingSegment] {
  match self {
    FriendMsg(message) => message.segments
    GroupMsg(message) => message.segments
    TempMsg(message) => message.segments
  }
}

///|
pub fn IncomingMessage::message_seq(self : IncomingMessage) -> String {
  match self {
    FriendMsg(message) => message.message_seq
    GroupMsg(message) => message.message_seq
    TempMsg(message) => message.message_seq
  }
}

///|
/// Python SDK `MilkyBot.bot_id` 的等价属性。
pub fn MilkyBot::bot_id(self : MilkyBot) -> String {
  self.self_id
}

///|
/// Python SDK `MilkyBot.startup()` 的等价入口（阻塞式运行事件循环）。
pub async fn MilkyBot::startup(self : MilkyBot) -> Unit raise MilkyError {
  self.start()
}

///|
/// 发送消息到事件来源（Python `MilkyBot.send`）。
pub async fn MilkyBot::send(
  self : MilkyBot,
  event : MilkyEvent,
  message : Array[OutgoingSegment],
) -> Unit raise MilkyError {
  match event.message() {
    None => ()
    Some(incoming) => {
      let scene = IncomingMessage::scene(incoming).to_string()
      if scene == "group" {
        let _ = self.client.send_group_message(
          IncomingMessage::peer_id(incoming),
          message,
        )
      } else if scene == "friend" {
        let _ = self.client.send_private_message(
          IncomingMessage::sender_id(incoming),
          message,
        )
      } else {
        ()
      }
    }
  }
}

///|
/// Python `MilkyBot.run` 的等价物：取登录信息 → SSE 事件循环 → 分发。
pub async fn MilkyBot::run(self : MilkyBot) -> Unit raise MilkyError {
  let info = self.client.get_login_info()
  self.self_id = info.uin
  self.client.events_sse(async fn(payload) {
    match MilkyEvent::parse(payload) {
      Some(event) => self.dispatch(event)
      None => ()
    }
  })
}
