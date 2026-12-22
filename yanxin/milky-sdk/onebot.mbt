// ── Milky SDK：OneBot v11 互转（MoonBit）─────────────────────────────
//
// 研心的通信层使用 OneBot v11 事件/动作；本文件提供：
//   · `to_onebot_event`：Milky `message_receive` → OneBot message 事件；
//   · `outgoing_from_onebot`：OneBot message 参数 → Milky OutgoingSegment。

///|
fn onebot_segment(type_ : String, data : Json) -> Json {
  Json::object({ "type": Json::string(type_), "data": data })
}

///|
pub fn incoming_segment_to_onebot(segment : IncomingSegment) -> Json {
  match segment {
    Text(text) =>
      onebot_segment("text", Json::object({ "text": Json::string(text) }))
    Mention(user_id) =>
      onebot_segment("at", Json::object({ "qq": Json::string(user_id) }))
    MentionAll =>
      onebot_segment("at", Json::object({ "qq": Json::string("all") }))
    Face(face_id) =>
      onebot_segment("face", Json::object({ "id": Json::string(face_id) }))
    Reply(message_seq) =>
      onebot_segment(
        "reply",
        Json::object({ "id": Json::number(message_seq.to_double()) }),
      )
    Image(resource_id, temp_url, _, _, summary, sub_type) =>
      onebot_segment(
        "image",
        Json::object({
          "file": Json::string(resource_id),
          "url": Json::string(temp_url),
          "summary": Json::string(summary),
          "sub_type": Json::string(sub_type.to_string()),
        }),
      )
    Record(resource_id, temp_url, _) =>
      onebot_segment(
        "record",
        Json::object({
          "file": Json::string(resource_id),
          "url": Json::string(temp_url),
        }),
      )
    Video(resource_id, temp_url, _, _, _) =>
      onebot_segment(
        "video",
        Json::object({
          "file": Json::string(resource_id),
          "url": Json::string(temp_url),
        }),
      )
    File(file_id, file_name, file_size, file_hash) =>
      onebot_segment(
        "file",
        Json::object({
          "file_id": Json::string(file_id),
          "name": Json::string(file_name),
          "size": Json::number(file_size.to_double()),
          "file_hash": Json::string(file_hash),
        }),
      )
    Forward(forward_id) =>
      onebot_segment(
        "forward",
        Json::object({ "id": Json::string(forward_id) }),
      )
    MarketFace(url) =>
      onebot_segment("image", Json::object({ "url": Json::string(url) }))
    LightApp(app_name, _) =>
      onebot_segment(
        "text",
        Json::object({ "text": Json::string("[小程序] " + app_name) }),
      )
    Xml(_, _) =>
      onebot_segment(
        "text",
        Json::object({ "text": Json::string("[卡片消息]") }),
      )
  }
}

///|
fn trim_space(text : String) -> String {
  let chars = text.to_array()
  let mut start = 0
  let mut end = chars.length()
  while start < end && (chars[start] == ' ' || chars[start] == '\n') {
    start += 1
  }
  while end > start && (chars[end - 1] == ' ' || chars[end - 1] == '\n') {
    end -= 1
  }
  let builder = StringBuilder()
  for i in start..<end {
    builder.write_char(chars[i])
  }
  builder.to_string()
}

///|
/// OneBot v11 风格的消息文本：`@123`、`[图片]`、`[语音]`…
///
/// 与 `message2text`（Python SDK 等价，`[at:123]` / `[image]`）**刻意分开**：
/// OneBot 的 `raw_message` 要喂给研心的触发词与日志，用 OneBot 惯例更合适。
pub fn onebot_text(segments : Array[IncomingSegment]) -> String {
  let builder = StringBuilder()
  for segment in segments {
    match segment {
      Text(text) => builder.write_string(text)
      Mention(user_id) => builder.write_string("@" + user_id + " ")
      MentionAll => builder.write_string("@全体成员 ")
      Face(_) => builder.write_string("[表情]")
      Reply(_) => ()
      Image(_, _, _, _, _, _) => builder.write_string("[图片]")
      Record(_, _, _) => builder.write_string("[语音]")
      Video(_, _, _, _, _) => builder.write_string("[视频]")
      File(_, file_name, _, _) => builder.write_string("[文件] " + file_name)
      Forward(_) => builder.write_string("[合并转发]")
      MarketFace(_) => builder.write_string("[表情]")
      LightApp(app_name, _) => builder.write_string("[小程序] " + app_name)
      Xml(_, _) => builder.write_string("[卡片消息]")
    }
  }
  trim_space(builder.to_string())
}

///|
/// Milky `message_receive` → OneBot v11 `message` 事件；其它事件返回 None。
pub fn to_onebot_event(
  event : MilkyEvent,
  self_id : String,
  owner_id : String,
) -> Json? {
  if event.event_type.to_string() != "message_receive" {
    return None
  }
  let data = event.data
  let message = IncomingMessage::parse(data)
  let scene = IncomingMessage::scene(message)
  let sender_id = IncomingMessage::sender_id(message)
  if sender_id == self_id {
    return None
  }
  let segments : Array[Json] = []
  for segment in IncomingMessage::segments(message) {
    segments.push(incoming_segment_to_onebot(segment))
  }
  let fields : Map[String, Json] = Map([])
  fields["post_type"] = Json::string("message")
  match scene {
    Group => {
      fields["message_type"] = Json::string("group")
      fields["sub_type"] = Json::string("normal")
      fields["group_id"] = Json::string(IncomingMessage::peer_id(message))
      fields["user_id"] = Json::string(sender_id)
    }
    Temp => {
      fields["message_type"] = Json::string("private")
      fields["sub_type"] = Json::string("group")
      fields["user_id"] = Json::string(sender_id)
      fields["group_id"] = Json::string(IncomingMessage::peer_id(message))
    }
    Friend => {
      fields["message_type"] = Json::string("private")
      fields["sub_type"] = Json::string("friend")
      let uid = if owner_id != "" { owner_id } else { sender_id }
      fields["user_id"] = Json::string(uid)
    }
  }
  fields["self_id"] = Json::string(self_id)
  fields["message_id"] = Json::string(IncomingMessage::message_seq(message))
  fields["message"] = Json::array(segments)
  fields["raw_message"] = Json::string(
    onebot_text(IncomingMessage::segments(message)),
  )
  fields["message_format"] = Json::string("array")
  fields["time"] = Json::number(event.time.to_double())
  fields["sender"] = Json::object({
    "user_id": Json::string(sender_id),
    "nickname": Json::string(sender_nickname(message)),
  })
  Some(Json::object(fields))
}

///|
fn sender_nickname(message : IncomingMessage) -> String {
  match message {
    FriendMsg(value) => value.friend.nickname
    GroupMsg(value) =>
      if value.group_member.card != "" {
        value.group_member.card
      } else {
        value.group_member.nickname
      }
    TempMsg(_) => ""
  }
}

///|
/// OneBot message 参数（段数组或纯字符串）→ Milky OutgoingSegment 数组。
pub fn outgoing_from_onebot(message : Json) -> Array[OutgoingSegment] {
  let items = match message {
    Array(items) => items
    String(text) =>
      [onebot_segment("text", Json::object({ "text": Json::string(text) }))]
    _ => []
  }
  let out : Array[OutgoingSegment] = []
  for item in items {
    let kind = json_str(item, "type")
    let data = json_obj(item, "data")
    match kind {
      "text" => out.push(Text(json_str(data, "text")))
      "at" => {
        let qq = json_str(data, "qq")
        if qq == "all" {
          out.push(MentionAll)
        } else if qq != "" {
          out.push(Mention(qq))
        }
      }
      "face" => {
        let id = json_str(data, "id")
        if id != "" {
          out.push(Face(id))
        }
      }
      "reply" => {
        let id = json_str(data, "id")
        if id != "" {
          let seq = @string.parse_double(id).to_int64() catch { _ => 0L }
          out.push(Reply(seq))
        }
      }
      "image" => {
        let uri = {
          let file = json_str(data, "file")
          if file != "" {
            file
          } else {
            json_str(data, "url")
          }
        }
        if uri != "" {
          out.push(Image(uri, json_str(data, "summary"), Normal))
        }
      }
      "record" => {
        let uri = {
          let file = json_str(data, "file")
          if file != "" {
            file
          } else {
            json_str(data, "url")
          }
        }
        if uri != "" {
          out.push(Record(uri))
        }
      }
      "video" => {
        let uri = {
          let file = json_str(data, "file")
          if file != "" {
            file
          } else {
            json_str(data, "url")
          }
        }
        if uri != "" {
          out.push(Video(uri, json_str(data, "thumb_uri")))
        }
      }
      _ => ()
    }
  }
  out
}
