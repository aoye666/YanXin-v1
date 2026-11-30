///|
/// JSON 数字 → 平台 id 字符串（避免 Int32 溢出，QQ 号可到 10 位）。
fn number_to_id(value : Double) -> String {
  let text = value.to_string()
  if text.has_suffix(".0") {
    text[:text.length() - 2].to_owned()
  } else {
    text
  }
}

///|
/// 取 JSON 字段的字符串形式（字符串 / 数字都接受）。
fn field_id(value : Json, key : String) -> String {
  match value {
    Object(map) =>
      match map.get(key) {
        Some(String(text)) => text
        Some(Number(number, ..)) => number_to_id(number)
        _ => ""
      }
    _ => ""
  }
}

///|
/// 解析 OneBot 11 消息段数组。
fn onebot11_parse_segments(value : Json) -> Array[MessageSegment] {
  let segments : Array[MessageSegment] = []
  match value {
    Array(items) =>
      for item in items {
        let kind = json_string(item, "type")
        let data = match item {
          Object(map) =>
            match map.get("data") {
              Some(value) => value
              None => Json::null()
            }
          _ => Json::null()
        }
        match kind {
          "text" => segments.push(Text(json_string(data, "text")))
          "image" =>
            segments.push(
              Image(json_string(data, "url"), json_string(data, "file")),
            )
          "face" => segments.push(Face(field_id(data, "id")))
          "file" =>
            segments.push(
              File(json_string(data, "name"), json_string(data, "url")),
            )
          "at" => segments.push(At(field_id(data, "qq")))
          "reply" => segments.push(Quote(field_id(data, "id")))
          "record" => segments.push(Voice(json_string(data, "url")))
          "video" => segments.push(Video(json_string(data, "url")))
          other => segments.push(Unknown(other))
        }
      }
    String(text) => segments.push(Text(text))
    _ => ()
  }
  segments
}

///|
/// 解析 OneBot 11 事件；非消息事件返回 `None`。
pub fn onebot11_parse_event(
  payload : String,
  account_id : String,
) -> MessageEvent? {
  let value = @json.parse(payload) catch { _ => return None }
  let post_type = json_string(value, "post_type")
  if post_type != "message" {
    return None
  }
  let message_type = json_string(value, "message_type")
  let scene = match message_type {
    "private" => Private
    "group" => Group
    _ => return None
  }
  let group_id = match scene {
    Group => Some(field_id(value, "group_id"))
    Private => None
  }
  let sender_json = match value {
    Object(map) =>
      match map.get("sender") {
        Some(value) => value
        None => Json::null()
      }
    _ => Json::null()
  }
  let message = match value {
    Object(map) =>
      match map.get("message") {
        Some(value) => value
        None => Json::null()
      }
    _ => Json::null()
  }
  let time_ms = match value {
    Object(map) =>
      match map.get("time") {
        Some(Number(seconds, ..)) => seconds * 1000.0
        _ => 0.0
      }
    _ => 0.0
  }
  Some(
    MessageEvent::new(
      field_id(value, "message_id"),
      "onebot11",
      account_id,
      scene,
      Sender::new(
        field_id(sender_json, "user_id"),
        nickname=json_string(sender_json, "nickname"),
      ),
      onebot11_parse_segments(message),
      timestamp_ms=time_ms,
      group_id~,
      raw=value,
    ),
  )
}

///|
/// 统一消息段 → OneBot 11 消息段 JSON。
pub fn onebot11_encode_segments(
  segments : Array[MessageSegment],
) -> Array[Json] {
  let out : Array[Json] = []
  for segment in segments {
    match segment {
      Text(text) =>
        out.push(
          Json::object({
            "type": Json::string("text"),
            "data": Json::object({ "text": Json::string(text) }),
          }),
        )
      Image(url, file) =>
        out.push(
          Json::object({
            "type": Json::string("image"),
            "data": Json::object({
              "file": Json::string(if file != "" { file } else { url }),
              "url": Json::string(url),
            }),
          }),
        )
      Face(id) =>
        out.push(
          Json::object({
            "type": Json::string("face"),
            "data": Json::object({ "id": Json::string(id) }),
          }),
        )
      File(name, url) =>
        out.push(
          Json::object({
            "type": Json::string("file"),
            "data": Json::object({
              "name": Json::string(name),
              "url": Json::string(url),
            }),
          }),
        )
      At(user_id) =>
        out.push(
          Json::object({
            "type": Json::string("at"),
            "data": Json::object({ "qq": Json::string(user_id) }),
          }),
        )
      Quote(message_id) =>
        out.push(
          Json::object({
            "type": Json::string("reply"),
            "data": Json::object({ "id": Json::string(message_id) }),
          }),
        )
      Voice(url) =>
        out.push(
          Json::object({
            "type": Json::string("record"),
            "data": Json::object({ "url": Json::string(url) }),
          }),
        )
      Video(url) =>
        out.push(
          Json::object({
            "type": Json::string("video"),
            "data": Json::object({ "url": Json::string(url) }),
          }),
        )
      Unknown(raw) =>
        out.push(
          Json::object({
            "type": Json::string("text"),
            "data": Json::object({ "text": Json::string(raw) }),
          }),
        )
    }
  }
  out
}

///|
/// 编码 OneBot 11 动作请求。
pub fn onebot11_encode_action(action : BotAction) -> Json raise ChannelError {
  match action {
    SendMessage(send) => {
      let segments = onebot11_encode_segments(send.segments)
      match send.scene {
        Private =>
          Json::object({
            "action": Json::string("send_private_msg"),
            "params": Json::object({
              "user_id": Json::string(send.target_id),
              "message": Json::array(segments),
            }),
          })
        Group =>
          Json::object({
            "action": Json::string("send_group_msg"),
            "params": Json::object({
              "group_id": Json::string(send.target_id),
              "message": Json::array(segments),
            }),
          })
      }
    }
    Recall(message_id) =>
      Json::object({
        "action": Json::string("delete_msg"),
        "params": Json::object({ "message_id": Json::string(message_id) }),
      })
    GroupAdmin(admin) => {
      let action_name = match admin.action {
        "ban" => "set_group_ban"
        "kick" => "set_group_kick"
        _ => raise channel_error("未知群管动作：\{admin.action}")
      }
      Json::object({
        "action": Json::string(action_name),
        "params": Json::object({
          "group_id": Json::string(admin.group_id),
          "user_id": Json::string(admin.user_id),
        }),
      })
    }
  }
}
