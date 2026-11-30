///|
/// 解析 Milky 接收消息段（IncomingSegment）。
fn milky_parse_segments(segments_json : Json) -> Array[MessageSegment] {
  let segments : Array[MessageSegment] = []
  match segments_json {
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
          "mention" => segments.push(At(field_id(data, "user_id")))
          "mention_all" => segments.push(At("all"))
          "face" => segments.push(Face(json_string(data, "face_id")))
          "reply" => segments.push(Quote(field_id(data, "message_seq")))
          "image" =>
            segments.push(
              Image(
                json_string(data, "temp_url"),
                json_string(data, "resource_id"),
              ),
            )
          "record" => segments.push(Voice(json_string(data, "temp_url")))
          "video" => segments.push(Video(json_string(data, "temp_url")))
          "file" =>
            segments.push(
              File(json_string(data, "file_name"), json_string(data, "file_id")),
            )
          other => segments.push(Unknown(other))
        }
      }
    _ => ()
  }
  segments
}

///|
/// 解析 Milky 事件；非 `message_receive` 返回 `None`。
pub fn milky_parse_event(
  payload : String,
  account_id : String,
) -> MessageEvent? {
  let value = @json.parse(payload) catch { _ => return None }
  let event_type = json_string(value, "event_type")
  if event_type != "message_receive" {
    return None
  }
  let data = match value {
    Object(map) =>
      match map.get("data") {
        Some(value) => value
        None => return None
      }
    _ => return None
  }
  let scene_text = json_string(data, "message_scene")
  let scene = match scene_text {
    "friend" => Private
    "group" => Group
    _ => return None
  }
  let group_id = match scene {
    Group => Some(field_id(data, "peer_id"))
    Private => None
  }
  let time_ms = match data {
    Object(map) =>
      match map.get("time") {
        Some(Number(seconds, ..)) => seconds * 1000.0
        _ => 0.0
      }
    _ => 0.0
  }
  let segments = match data {
    Object(map) =>
      match map.get("segments") {
        Some(value) => milky_parse_segments(value)
        None => []
      }
    _ => []
  }
  Some(
    MessageEvent::new(
      field_id(data, "message_seq"),
      "milky",
      account_id,
      scene,
      Sender::new(field_id(data, "sender_id")),
      segments,
      timestamp_ms=time_ms,
      group_id~,
      raw=value,
    ),
  )
}

///|
/// 统一消息段 → Milky 发送消息段（OutgoingSegment）。
pub fn milky_encode_segments(segments : Array[MessageSegment]) -> Array[Json] {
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
      Image(url, file) => {
        let uri = if url != "" { url } else { file }
        out.push(
          Json::object({
            "type": Json::string("image"),
            "data": Json::object({ "uri": Json::string(uri) }),
          }),
        )
      }
      Face(id) =>
        out.push(
          Json::object({
            "type": Json::string("face"),
            "data": Json::object({ "face_id": Json::string(id) }),
          }),
        )
      File(name, url) =>
        out.push(
          Json::object({
            "type": Json::string("file"),
            "data": Json::object({
              "file_name": Json::string(name),
              "file_id": Json::string(url),
            }),
          }),
        )
      At(user_id) =>
        out.push(
          Json::object({
            "type": Json::string("mention"),
            "data": Json::object({ "user_id": Json::string(user_id) }),
          }),
        )
      Quote(message_id) =>
        out.push(
          Json::object({
            "type": Json::string("reply"),
            "data": Json::object({ "message_seq": Json::string(message_id) }),
          }),
        )
      Voice(url) =>
        out.push(
          Json::object({
            "type": Json::string("record"),
            "data": Json::object({ "uri": Json::string(url) }),
          }),
        )
      Video(url) =>
        out.push(
          Json::object({
            "type": Json::string("video"),
            "data": Json::object({ "uri": Json::string(url) }),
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
/// 编码 Milky 动作：`{action, params}`，由宿主 POST 到 `/api/<action>`。
pub fn milky_encode_action(action : BotAction) -> Json raise ChannelError {
  match action {
    SendMessage(send) => {
      let segments = milky_encode_segments(send.segments)
      match send.scene {
        Private =>
          Json::object({
            "action": Json::string("send_private_message"),
            "params": Json::object({
              "user_id": Json::string(send.target_id),
              "message": Json::array(segments),
            }),
          })
        Group =>
          Json::object({
            "action": Json::string("send_group_message"),
            "params": Json::object({
              "group_id": Json::string(send.target_id),
              "message": Json::array(segments),
            }),
          })
      }
    }
    Recall(message_id) =>
      Json::object({
        "action": Json::string("recall_private_message"),
        "params": Json::object({ "message_seq": Json::string(message_id) }),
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
