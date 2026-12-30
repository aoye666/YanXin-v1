///|
/// 附件 URL 统一成绝对地址（QQ 偶尔给协议相对地址）。
fn absolute_media_url(url : String) -> String {
  if url.contains("://") {
    url
  } else if url.contains("//") {
    "https:" + url
  } else {
    url
  }
}

///|
/// 取 QQ 官方消息附件（图片 → Image，其它 → File，C10）。
fn attachment_segments(d : Json) -> Array[MessageSegment] {
  let out : Array[MessageSegment] = []
  match d {
    Object(map) =>
      match map.get("attachments") {
        Some(Array(items)) =>
          for item in items {
            let content_type = json_string(item, "content_type")
            let url = absolute_media_url(json_string(item, "url"))
            if url != "" {
              if content_type.contains("image/") {
                out.push(Image(url, url))
              } else {
                let filename = match item {
                  Object(fields) =>
                    match fields.get("filename") {
                      Some(String(name)) => name
                      _ => "attachment"
                    }
                  _ => "attachment"
                }
                out.push(File(filename, url))
              }
            }
          }
        _ => ()
      }
    _ => ()
  }
  out
}

///|
/// 消息正文 + 图片附件 → 统一消息段；全空时保留空文本段。
fn message_segments(content : String, d : Json) -> Array[MessageSegment] {
  let segments : Array[MessageSegment] = []
  if content != "" {
    segments.push(Text(content))
  }
  for attachment in attachment_segments(d) {
    segments.push(attachment)
  }
  if segments.length() == 0 {
    segments.push(Text(""))
  }
  segments
}

///|
/// 解析 QQ 官方 Bot 事件（C2C_MESSAGE_CREATE / GROUP_AT_MESSAGE_CREATE）。
///
/// 官方 API 只支持私聊 C2C 与群内 @ 机器人两种场景；
/// 其他事件返回 `None`。
pub fn qqofficial_parse_event(
  payload : String,
  account_id : String,
) -> MessageEvent? {
  let value = @json.parse(payload) catch { _ => return None }
  let kind = json_string(value, "t")
  if kind != "C2C_MESSAGE_CREATE" && kind != "GROUP_AT_MESSAGE_CREATE" {
    return None
  }
  let d = match value {
    Object(map) =>
      match map.get("d") {
        Some(value) => value
        None => return None
      }
    _ => return None
  }
  let id = json_string(d, "id")
  let content = json_string(d, "content")
  let segments = message_segments(content, d)
  if kind == "C2C_MESSAGE_CREATE" {
    let author = match d {
      Object(map) =>
        match map.get("author") {
          Some(value) => value
          None => return None
        }
      _ => return None
    }
    let openid = json_string(author, "user_openid")
    if openid == "" {
      return None
    }
    Some(
      MessageEvent::new(
        id,
        "qq-official",
        account_id,
        Private,
        Sender::new(openid),
        segments,
        raw=value,
      ),
    )
  } else {
    let group_openid = json_string(d, "group_openid")
    let author = match d {
      Object(map) =>
        match map.get("author") {
          Some(value) => value
          None => return None
        }
      _ => return None
    }
    let member_id = match json_string(author, "member_openid") {
      "" => json_string(author, "user_openid")
      value => value
    }
    Some(
      MessageEvent::new(
        id,
        "qq-official",
        account_id,
        Group,
        Sender::new(member_id),
        segments,
        group_id=Some(group_openid),
        raw=value,
      ),
    )
  }
}

///|
/// 统一消息段 → QQ 官方 `content` 文本 + 图片 URL 列表。
///
/// QQ 官方消息体是 `content` 文本与单独的 `media` 字段（图片先上传拿 file_info），
/// 这里只生成**文本部分**与图片占位；图片上传由宿主按 `media` 列表处理。
pub fn qqofficial_encode_action(action : BotAction) -> Json raise ChannelError {
  match action {
    SendMessage(send) => {
      let text = StringBuilder()
      let images : Array[Json] = []
      for segment in send.segments {
        match segment {
          Text(content) => text.write_string(content)
          Image(url, _) => images.push(Json::string(url))
          Face(id) => text.write_string("[表情:" + id + "]")
          At(user_id) => text.write_string("<@" + user_id + ">")
          File(name, url) =>
            text.write_string("[文件:" + name + " " + url + "]")
          Quote(_) => ()
          Voice(url) => text.write_string("[语音:" + url + "]")
          Video(url) => text.write_string("[视频:" + url + "]")
          Unknown(raw) => text.write_string(raw)
        }
      }
      let path = match send.scene {
        Private => "/v2/users/" + send.target_id + "/messages"
        Group => "/v2/groups/" + send.target_id + "/messages"
      }
      let body = Json::object({
        "content": Json::string(text.to_string()),
        "msg_type": Json::number(0.0),
        "msg_id": Json::string(send.reply_to),
        "msg_seq": Json::number(1.0),
      })
      Json::object({
        "action": Json::string("send_message"),
        "method": Json::string("POST"),
        "path": Json::string(path),
        "body": body,
        "media": Json::array(images),
      })
    }
    Recall(_) => raise channel_error("QQ 官方渠道第一版不支持撤回")
    GroupAdmin(_) => raise channel_error("QQ 官方渠道不支持群管动作")
  }
}
