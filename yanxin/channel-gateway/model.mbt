///|
/// 渠道层错误。
pub(all) suberror ChannelError {
  ChannelError(message~ : String)
}

///|
pub fn channel_error(message : String) -> ChannelError {
  ChannelError::ChannelError(message~)
}

///|
/// 消息场景：私聊 / 群聊。
pub(all) enum MessageScene {
  Private
  Group
}

///|
pub fn MessageScene::to_string(self : MessageScene) -> String {
  match self {
    Private => "private"
    Group => "group"
  }
}

///|
pub fn MessageScene::from_string(
  value : String,
) -> MessageScene raise ChannelError {
  match value {
    "private" => Private
    "group" => Group
    _ => raise channel_error("未知消息场景：\{value}")
  }
}

///|
/// 发送者。
pub struct Sender {
  user_id : String
  nickname : String
  is_owner : Bool
}

///|
pub fn Sender::new(
  user_id : String,
  nickname~ : String = "",
  is_owner~ : Bool = false,
) -> Sender {
  { user_id, nickname, is_owner, }
}

///|
/// 统一消息段。
///
/// - `Image(url, file)`：url 优先，file 是协议侧资源 id（Milky resource_id / OneBot file）
/// - `File(name, url)`：文件名 + 下载地址 / 资源 id
pub(all) enum MessageSegment {
  Text(String)
  Image(String, String)
  Face(String)
  File(String, String)
  At(String)
  Quote(String)
  Voice(String)
  Video(String)
  Unknown(String)
}

///|
pub fn MessageSegment::kind(self : MessageSegment) -> String {
  match self {
    Text(_) => "text"
    Image(_, _) => "image"
    Face(_) => "face"
    File(_, _) => "file"
    At(_) => "at"
    Quote(_) => "quote"
    Voice(_) => "voice"
    Video(_) => "video"
    Unknown(_) => "unknown"
  }
}

///|
pub fn MessageSegment::to_json(self : MessageSegment) -> Json {
  match self {
    Text(text) =>
      Json::object({ "kind": Json::string("text"), "text": Json::string(text) })
    Image(url, file) =>
      Json::object({
        "kind": Json::string("image"),
        "url": Json::string(url),
        "file": Json::string(file),
      })
    Face(id) =>
      Json::object({ "kind": Json::string("face"), "id": Json::string(id) })
    File(name, url) =>
      Json::object({
        "kind": Json::string("file"),
        "name": Json::string(name),
        "url": Json::string(url),
      })
    At(user_id) =>
      Json::object({
        "kind": Json::string("at"),
        "user_id": Json::string(user_id),
      })
    Quote(message_id) =>
      Json::object({
        "kind": Json::string("quote"),
        "message_id": Json::string(message_id),
      })
    Voice(url) =>
      Json::object({ "kind": Json::string("voice"), "url": Json::string(url) })
    Video(url) =>
      Json::object({ "kind": Json::string("video"), "url": Json::string(url) })
    Unknown(raw) =>
      Json::object({ "kind": Json::string("unknown"), "raw": Json::string(raw) })
  }
}

///|
fn json_string(value : Json, key : String) -> String {
  match value {
    Object(map) =>
      match map.get(key) {
        Some(String(text)) => text
        _ => ""
      }
    _ => ""
  }
}

///|
pub fn MessageSegment::from_json(value : Json) -> MessageSegment {
  let kind = json_string(value, "kind")
  match kind {
    "text" => Text(json_string(value, "text"))
    "image" => Image(json_string(value, "url"), json_string(value, "file"))
    "face" => Face(json_string(value, "id"))
    "file" => File(json_string(value, "name"), json_string(value, "url"))
    "at" => At(json_string(value, "user_id"))
    "quote" => Quote(json_string(value, "message_id"))
    "voice" => Voice(json_string(value, "url"))
    "video" => Video(json_string(value, "url"))
    _ => Unknown(value.stringify())
  }
}

///|
/// 统一消息事件。
pub struct MessageEvent {
  id : String
  channel : String
  account_id : String
  scene : MessageScene
  group_id : String?
  sender : Sender
  segments : Array[MessageSegment]
  timestamp_ms : Double
  raw : Json
}

///|
pub fn MessageEvent::new(
  id : String,
  channel : String,
  account_id : String,
  scene : MessageScene,
  sender : Sender,
  segments : Array[MessageSegment],
  timestamp_ms~ : Double = 0.0,
  group_id~ : String? = None,
  raw~ : Json = Json::null(),
) -> MessageEvent {
  {
    id,
    channel,
    account_id,
    scene,
    group_id,
    sender,
    segments,
    timestamp_ms,
    raw,
  }
}

///|
pub fn MessageEvent::id(self : MessageEvent) -> String {
  self.id
}

///|
pub fn MessageEvent::scene(self : MessageEvent) -> MessageScene {
  self.scene
}

///|
pub fn MessageEvent::sender(self : MessageEvent) -> Sender {
  self.sender
}

///|
pub fn MessageEvent::segments(self : MessageEvent) -> Array[MessageSegment] {
  self.segments
}

///|
pub fn MessageEvent::text(self : MessageEvent) -> String {
  let builder = StringBuilder()
  for segment in self.segments {
    match segment {
      Text(text) => builder.write_string(text)
      _ => ()
    }
  }
  builder.to_string()
}

///|
pub fn MessageEvent::to_json(self : MessageEvent) -> Json {
  let segments : Array[Json] = []
  for segment in self.segments {
    segments.push(segment.to_json())
  }
  let group_id = match self.group_id {
    Some(value) => Json::string(value)
    None => Json::null()
  }
  Json::object({
    "id": Json::string(self.id),
    "channel": Json::string(self.channel),
    "account_id": Json::string(self.account_id),
    "scene": Json::string(self.scene.to_string()),
    "group_id": group_id,
    "sender": Json::object({
      "user_id": Json::string(self.sender.user_id),
      "nickname": Json::string(self.sender.nickname),
      "is_owner": Json::boolean(self.sender.is_owner),
    }),
    "segments": Json::array(segments),
    "timestamp_ms": Json::number(self.timestamp_ms),
    "raw": self.raw,
  })
}

///|
pub fn MessageEvent::from_json(value : Json) -> MessageEvent raise ChannelError {
  let map = match value {
    Object(map) => map
    _ => raise channel_error("消息事件不是对象")
  }
  let scene_text = json_string(value, "scene")
  let scene = MessageScene::from_string(scene_text) catch {
    _ => raise channel_error("消息场景非法：\{scene_text}")
  }
  let group_id = match map.get("group_id") {
    Some(String(text)) => Some(text)
    _ => None
  }
  let sender_json = match map.get("sender") {
    Some(value) => value
    None => Json::null()
  }
  let segments_json = match map.get("segments") {
    Some(Array(items)) => items
    _ => []
  }
  let segments : Array[MessageSegment] = []
  for item in segments_json {
    segments.push(MessageSegment::from_json(item))
  }
  {
    id: json_string(value, "id"),
    channel: json_string(value, "channel"),
    account_id: json_string(value, "account_id"),
    scene,
    group_id,
    sender: Sender::new(
      json_string(sender_json, "user_id"),
      nickname=json_string(sender_json, "nickname"),
      is_owner=match sender_json {
        Object(map) =>
          match map.get("is_owner") {
            Some(True) => true
            _ => false
          }
        _ => false
      },
    ),
    segments,
    timestamp_ms: match map.get("timestamp_ms") {
      Some(Number(value, ..)) => value
      _ => 0.0
    },
    raw: match map.get("raw") {
      Some(value) => value
      None => Json::null()
    },
  }
}

///|
/// 发送消息动作。
pub struct SendMessageAction {
  scene : MessageScene
  target_id : String
  segments : Array[MessageSegment]
  reply_to : String
}

///|
pub fn SendMessageAction::new(
  scene : MessageScene,
  target_id : String,
  segments : Array[MessageSegment],
  reply_to~ : String = "",
) -> SendMessageAction {
  { scene, target_id, segments, reply_to, }
}

///|
/// 群管动作。
pub struct GroupAdminAction {
  action : String
  group_id : String
  user_id : String
}

///|
pub fn GroupAdminAction::new(
  action : String,
  group_id : String,
  user_id~ : String = "",
) -> GroupAdminAction {
  { action, group_id, user_id, }
}

///|
/// 统一机器人动作。
pub(all) enum BotAction {
  SendMessage(SendMessageAction)
  Recall(String)
  GroupAdmin(GroupAdminAction)
}

///|
pub fn BotAction::kind(self : BotAction) -> String {
  match self {
    SendMessage(_) => "send_message"
    Recall(_) => "recall"
    GroupAdmin(_) => "group_admin"
  }
}

///|
pub fn BotAction::to_json(self : BotAction) -> Json {
  match self {
    SendMessage(action) => {
      let segments : Array[Json] = []
      for segment in action.segments {
        segments.push(segment.to_json())
      }
      Json::object({
        "action": Json::string("send_message"),
        "scene": Json::string(action.scene.to_string()),
        "target_id": Json::string(action.target_id),
        "segments": Json::array(segments),
        "reply_to": Json::string(action.reply_to),
      })
    }
    Recall(message_id) =>
      Json::object({
        "action": Json::string("recall"),
        "message_id": Json::string(message_id),
      })
    GroupAdmin(action) =>
      Json::object({
        "action": Json::string("group_admin"),
        "op": Json::string(action.action),
        "group_id": Json::string(action.group_id),
        "user_id": Json::string(action.user_id),
      })
  }
}

///|
pub fn BotAction::from_json(value : Json) -> BotAction raise ChannelError {
  let kind = json_string(value, "action")
  match kind {
    "send_message" => {
      let scene_text = json_string(value, "scene")
      let scene = MessageScene::from_string(scene_text) catch {
        _ => raise channel_error("动作场景非法：\{scene_text}")
      }
      let segments_json = match value {
        Object(map) =>
          match map.get("segments") {
            Some(Array(items)) => items
            _ => []
          }
        _ => []
      }
      let segments : Array[MessageSegment] = []
      for item in segments_json {
        segments.push(MessageSegment::from_json(item))
      }
      SendMessage(
        SendMessageAction::new(
          scene,
          json_string(value, "target_id"),
          segments,
          reply_to=json_string(value, "reply_to"),
        ),
      )
    }
    "recall" => Recall(json_string(value, "message_id"))
    "group_admin" =>
      GroupAdmin(
        GroupAdminAction::new(
          json_string(value, "op"),
          json_string(value, "group_id"),
          user_id=json_string(value, "user_id"),
        ),
      )
    _ => raise channel_error("未知动作：\{kind}")
  }
}
