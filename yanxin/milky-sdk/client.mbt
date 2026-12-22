// ── Milky SDK 客户端（MoonBit）────────────────────────────────────────
//
// 对齐 `notnotype/milky-python-sdk` 的 `MilkyClient` / `AsyncMilkyClient`：
//   · 所有 API 调用都是 POST `{base}/api/{action}`，请求体 JSON；
//   · 响应 `{status, retcode, data, message}`，status != ok / retcode != 0 抛错；
//   · 覆盖 Python SDK 的全部公开方法（系统 / 消息 / 好友 / 群 / 文件）。
//
// MoonBit 的 async 是唯一执行模型；Python 的「同步客户端」在本包里用
// `MilkyClient::run` + `@async.run_async_main` 承载（见 `client_sync` 辅助）。

///|
/// Milky API / HTTP 错误（对齐 Python SDK 的 MilkyError / MilkyHttpError）。
pub(all) suberror MilkyError {
  MilkyApiError(retcode~ : Int64, message~ : String)
  MilkyHttpError(status~ : Int32, message~ : String)
}

///|
fn api_error(retcode : Int64, message : String) -> MilkyError {
  MilkyApiError(retcode~, message~)
}

///|
fn http_error(status : Int32, message : String) -> MilkyError {
  MilkyHttpError(status~, message~)
}

///|
fn mk_obj(pairs : Array[(String, Json)]) -> Json {
  let map : Map[String, Json] = Map([])
  for pair in pairs {
    map[pair.0] = pair.1
  }
  Json::object(map)
}

///|
fn jstr(value : String) -> Json {
  Json::string(value)
}

///|
/// 数值型 id（QQ 号 / 群号 / message_seq）：能解析成数字就发 JSON 数字，
/// 与 Python SDK 的 int 参数一致；否则原样字符串。
fn jid(value : String) -> Json {
  let d = @string.parse_double(value) catch { _ => -1.0 }
  if d >= 0.0 {
    Json::number(d)
  } else {
    Json::string(value)
  }
}

///|
fn jint(value : Int64) -> Json {
  Json::number(value.to_double())
}

///|
fn jbool(value : Bool) -> Json {
  Json::boolean(value)
}

///|
/// Milky 客户端。一个实例对应一个 Yogurt/Milky 协议端。
pub struct MilkyClient {
  base_url : String
  access_token : String
  timeout_ms : Int32
}

///|
pub fn MilkyClient::new(
  base_url : String,
  access_token~ : String = "",
  timeout_ms~ : Int32 = 30_000,
) -> MilkyClient {
  { base_url: strip_trailing_slash(base_url), access_token, timeout_ms, }
}

///|
fn strip_trailing_slash(value : String) -> String {
  let chars = value.to_array()
  let mut end = chars.length()
  while end > 0 && chars[end - 1] == '/' {
    end -= 1
  }
  let builder = StringBuilder()
  for i in 0..<end {
    builder.write_char(chars[i])
  }
  builder.to_string()
}

///|
/// 关闭客户端（当前实现为一次性 HTTP 请求，无持久连接，等价空操作）。
pub fn MilkyClient::close(self : MilkyClient) -> Unit {
  let _ = self
}

///|
fn MilkyClient::headers(
  self : MilkyClient,
) -> Map[@http.CaseInsensitiveString, String] {
  let headers : Map[@http.CaseInsensitiveString, String] = Map([])
  headers[@http.CaseInsensitiveString("content-type")] = "application/json"
  if self.access_token != "" {
    headers[@http.CaseInsensitiveString("authorization")] = "Bearer " +
      self.access_token
  }
  headers
}

///|
/// 发一个 API 请求，返回 `data` 字段；与 Python SDK `_request` 等价。
pub async fn MilkyClient::request(
  self : MilkyClient,
  action : String,
  params : Json,
) -> Json raise MilkyError {
  let url = self.base_url + "/api/" + action
  let body = params.stringify()
  let outcome = @async.with_timeout_opt(self.timeout_ms, () => {
    @http.post(url, body, headers=self.headers())
  }) catch {
    error => raise http_error(0, "连接失败：\{error}")
  }
  let (response, data) = match outcome {
    Some(value) => value
    None => raise http_error(0, "请求超时：\{action}")
  }
  let status = response.code
  if status == 401 {
    raise http_error(
      401, "鉴权失败，未携带或提供了错误的 access_token",
    )
  }
  if status == 404 {
    raise http_error(404, "请求的 API 不存在：\{action}")
  }
  if status == 415 {
    raise http_error(415, "Content-Type 非 application/json")
  }
  if status != 200 {
    raise http_error(status, "HTTP 错误：\{status}")
  }
  let text = data.text() catch { _ => "" }
  let parsed = @json.parse(text) catch {
    _ => raise http_error(status, "无法解析响应：\{text}")
  }
  let reply = ApiResponse::parse(parsed)
  if reply.status != "ok" {
    raise api_error(reply.retcode, reply.message)
  }
  reply.data
}

// ── 系统 API ───────────────────────────────────────────────────────────

///|
pub async fn MilkyClient::get_login_info(
  self : MilkyClient,
) -> LoginInfo raise MilkyError {
  let data = self.request("get_login_info", Json::object({}))
  { uin: json_str(data, "uin"), nickname: json_str(data, "nickname"), }
}

///|
pub async fn MilkyClient::get_impl_info(
  self : MilkyClient,
) -> ImplInfo raise MilkyError {
  let data = self.request("get_impl_info", Json::object({}))
  {
    impl_name: json_str(data, "impl_name"),
    impl_version: json_str(data, "impl_version"),
    qq_protocol_version: json_str(data, "qq_protocol_version"),
    qq_protocol_type: json_str(data, "qq_protocol_type"),
    milky_version: json_str(data, "milky_version"),
  }
}

///|
pub async fn MilkyClient::get_user_profile(
  self : MilkyClient,
  user_id : String,
) -> UserProfile raise MilkyError {
  let data = self.request(
    "get_user_profile",
    mk_obj([("user_id", jid(user_id))]),
  )
  {
    nickname: json_str(data, "nickname"),
    qid: json_str(data, "qid"),
    age: json_int(data, "age"),
    sex: Sex::from_string(json_str(data, "sex")),
    remark: json_str(data, "remark"),
    bio: json_str(data, "bio"),
    level: json_int(data, "level"),
    country: json_str(data, "country"),
    city: json_str(data, "city"),
    school: json_str(data, "school"),
  }
}

///|
pub async fn MilkyClient::get_friend_list(
  self : MilkyClient,
  no_cache~ : Bool = false,
) -> Array[FriendEntity] raise MilkyError {
  let data = self.request(
    "get_friend_list",
    mk_obj([("no_cache", jbool(no_cache))]),
  )
  let out : Array[FriendEntity] = []
  for item in json_array(data, "friends") {
    out.push(FriendEntity::from_json(item))
  }
  out
}

///|
pub async fn MilkyClient::get_friend_info(
  self : MilkyClient,
  user_id : String,
  no_cache~ : Bool = false,
) -> FriendEntity raise MilkyError {
  let data = self.request(
    "get_friend_info",
    mk_obj([("user_id", jid(user_id)), ("no_cache", jbool(no_cache))]),
  )
  FriendEntity::from_json(json_obj(data, "friend"))
}

///|
pub async fn MilkyClient::get_group_list(
  self : MilkyClient,
  no_cache~ : Bool = false,
) -> Array[GroupEntity] raise MilkyError {
  let data = self.request(
    "get_group_list",
    mk_obj([("no_cache", jbool(no_cache))]),
  )
  let out : Array[GroupEntity] = []
  for item in json_array(data, "groups") {
    out.push(GroupEntity::from_json(item))
  }
  out
}

///|
pub async fn MilkyClient::get_group_info(
  self : MilkyClient,
  group_id : String,
  no_cache~ : Bool = false,
) -> GroupEntity raise MilkyError {
  let data = self.request(
    "get_group_info",
    mk_obj([("group_id", jid(group_id)), ("no_cache", jbool(no_cache))]),
  )
  GroupEntity::from_json(json_obj(data, "group"))
}

///|
pub async fn MilkyClient::get_group_member_list(
  self : MilkyClient,
  group_id : String,
  no_cache~ : Bool = false,
) -> Array[GroupMemberEntity] raise MilkyError {
  let data = self.request(
    "get_group_member_list",
    mk_obj([("group_id", jid(group_id)), ("no_cache", jbool(no_cache))]),
  )
  let out : Array[GroupMemberEntity] = []
  for item in json_array(data, "members") {
    out.push(GroupMemberEntity::from_json(item))
  }
  out
}

///|
pub async fn MilkyClient::get_group_member_info(
  self : MilkyClient,
  group_id : String,
  user_id : String,
  no_cache~ : Bool = false,
) -> GroupMemberEntity raise MilkyError {
  let data = self.request(
    "get_group_member_info",
    mk_obj([
      ("group_id", jid(group_id)),
      ("user_id", jid(user_id)),
      ("no_cache", jbool(no_cache)),
    ]),
  )
  GroupMemberEntity::from_json(json_obj(data, "member"))
}

///|
pub async fn MilkyClient::get_cookies(
  self : MilkyClient,
  domain : String,
) -> String raise MilkyError {
  let data = self.request("get_cookies", mk_obj([("domain", jstr(domain))]))
  json_str(data, "cookies")
}

///|
pub async fn MilkyClient::get_csrf_token(
  self : MilkyClient,
) -> String raise MilkyError {
  let data = self.request("get_csrf_token", Json::object({}))
  json_str(data, "csrf_token")
}

// ── 消息 API ───────────────────────────────────────────────────────────

///|
pub async fn MilkyClient::send_private_message(
  self : MilkyClient,
  user_id : String,
  message : Array[OutgoingSegment],
) -> SendMessageResult raise MilkyError {
  let data = self.request(
    "send_private_message",
    mk_obj([
      ("user_id", jid(user_id)),
      ("message", outgoing_segments_to_json(message)),
    ]),
  )
  { message_seq: json_str(data, "message_seq"), time: json_int(data, "time"), }
}

///|
pub async fn MilkyClient::send_group_message(
  self : MilkyClient,
  group_id : String,
  message : Array[OutgoingSegment],
) -> SendMessageResult raise MilkyError {
  let data = self.request(
    "send_group_message",
    mk_obj([
      ("group_id", jid(group_id)),
      ("message", outgoing_segments_to_json(message)),
    ]),
  )
  { message_seq: json_str(data, "message_seq"), time: json_int(data, "time"), }
}

///|
pub async fn MilkyClient::recall_private_message(
  self : MilkyClient,
  user_id : String,
  message_seq : String,
) -> Unit raise MilkyError {
  let _ = self.request(
    "recall_private_message",
    mk_obj([("user_id", jid(user_id)), ("message_seq", jid(message_seq))]),
  )
}

///|
pub async fn MilkyClient::recall_group_message(
  self : MilkyClient,
  group_id : String,
  message_seq : String,
) -> Unit raise MilkyError {
  let _ = self.request(
    "recall_group_message",
    mk_obj([("group_id", jid(group_id)), ("message_seq", jid(message_seq))]),
  )
}

///|
pub async fn MilkyClient::get_message(
  self : MilkyClient,
  message_scene : MessageScene,
  peer_id : String,
  message_seq : String,
) -> IncomingMessage raise MilkyError {
  let data = self.request(
    "get_message",
    mk_obj([
      ("message_scene", jstr(message_scene.to_string())),
      ("peer_id", jid(peer_id)),
      ("message_seq", jid(message_seq)),
    ]),
  )
  IncomingMessage::parse(json_obj(data, "message"))
}

///|
pub async fn MilkyClient::get_history_messages(
  self : MilkyClient,
  message_scene : MessageScene,
  peer_id : String,
  start_message_seq~ : String = "",
  limit~ : Int64 = 20,
) -> (Array[IncomingMessage], String) raise MilkyError {
  let params : Array[(String, Json)] = [
    ("message_scene", jstr(message_scene.to_string())),
    ("peer_id", jid(peer_id)),
    ("limit", jint(limit)),
  ]
  if start_message_seq != "" {
    params.push(("start_message_seq", jid(start_message_seq)))
  }
  let data = self.request("get_history_messages", mk_obj(params))
  let messages : Array[IncomingMessage] = []
  for item in json_array(data, "messages") {
    messages.push(IncomingMessage::parse(item))
  }
  (messages, json_str(data, "next_message_seq"))
}

///|
pub async fn MilkyClient::get_resource_temp_url(
  self : MilkyClient,
  resource_id : String,
) -> ResourceTempUrl raise MilkyError {
  let data = self.request(
    "get_resource_temp_url",
    mk_obj([("resource_id", jstr(resource_id))]),
  )
  { url: json_str(data, "url"), }
}

///|
pub async fn MilkyClient::get_forwarded_messages(
  self : MilkyClient,
  forward_id : String,
) -> Array[IncomingForwardedMessage] raise MilkyError {
  let data = self.request(
    "get_forwarded_messages",
    mk_obj([("forward_id", jstr(forward_id))]),
  )
  let out : Array[IncomingForwardedMessage] = []
  for item in json_array(data, "messages") {
    out.push({
      sender_name: json_str(item, "sender_name"),
      avatar_url: json_str(item, "avatar_url"),
      time: json_int(item, "time"),
      segments: parse_segments(json_array(item, "segments")),
    })
  }
  out
}

///|
pub async fn MilkyClient::mark_message_as_read(
  self : MilkyClient,
  message_scene : MessageScene,
  peer_id : String,
  message_seq : String,
) -> Unit raise MilkyError {
  let _ = self.request(
    "mark_message_as_read",
    mk_obj([
      ("message_scene", jstr(message_scene.to_string())),
      ("peer_id", jid(peer_id)),
      ("message_seq", jid(message_seq)),
    ]),
  )
}

// ── 好友 API ───────────────────────────────────────────────────────────

///|
pub async fn MilkyClient::send_friend_nudge(
  self : MilkyClient,
  user_id : String,
  is_self~ : Bool = false,
) -> Unit raise MilkyError {
  let _ = self.request(
    "send_friend_nudge",
    mk_obj([("user_id", jid(user_id)), ("is_self", jbool(is_self))]),
  )
}

///|
pub async fn MilkyClient::send_profile_like(
  self : MilkyClient,
  user_id : String,
  count~ : Int64 = 1,
) -> Unit raise MilkyError {
  let _ = self.request(
    "send_profile_like",
    mk_obj([("user_id", jid(user_id)), ("count", jint(count))]),
  )
}

///|
pub async fn MilkyClient::get_friend_requests(
  self : MilkyClient,
  limit~ : Int64 = 20,
  is_filtered~ : Bool = false,
) -> Array[FriendRequest] raise MilkyError {
  let data = self.request(
    "get_friend_requests",
    mk_obj([("limit", jint(limit)), ("is_filtered", jbool(is_filtered))]),
  )
  let out : Array[FriendRequest] = []
  for item in json_array(data, "requests") {
    out.push(FriendRequest::from_json(item))
  }
  out
}

///|
pub async fn MilkyClient::accept_friend_request(
  self : MilkyClient,
  initiator_uid : String,
  is_filtered~ : Bool = false,
) -> Unit raise MilkyError {
  let _ = self.request(
    "accept_friend_request",
    mk_obj([
      ("initiator_uid", jstr(initiator_uid)),
      ("is_filtered", jbool(is_filtered)),
    ]),
  )
}

///|
pub async fn MilkyClient::reject_friend_request(
  self : MilkyClient,
  initiator_uid : String,
  is_filtered~ : Bool = false,
  reason~ : String = "",
) -> Unit raise MilkyError {
  let params : Array[(String, Json)] = [
    ("initiator_uid", jstr(initiator_uid)),
    ("is_filtered", jbool(is_filtered)),
  ]
  if reason != "" {
    params.push(("reason", jstr(reason)))
  }
  let _ = self.request("reject_friend_request", mk_obj(params))
}

// ── 群聊 API ───────────────────────────────────────────────────────────

///|
pub async fn MilkyClient::set_group_name(
  self : MilkyClient,
  group_id : String,
  new_group_name : String,
) -> Unit raise MilkyError {
  let _ = self.request(
    "set_group_name",
    mk_obj([
      ("group_id", jid(group_id)),
      ("new_group_name", jstr(new_group_name)),
    ]),
  )
}

///|
pub async fn MilkyClient::set_group_avatar(
  self : MilkyClient,
  group_id : String,
  image_uri : String,
) -> Unit raise MilkyError {
  let _ = self.request(
    "set_group_avatar",
    mk_obj([("group_id", jid(group_id)), ("image_uri", jstr(image_uri))]),
  )
}

///|
pub async fn MilkyClient::set_group_member_card(
  self : MilkyClient,
  group_id : String,
  user_id : String,
  card : String,
) -> Unit raise MilkyError {
  let _ = self.request(
    "set_group_member_card",
    mk_obj([
      ("group_id", jid(group_id)),
      ("user_id", jid(user_id)),
      ("card", jstr(card)),
    ]),
  )
}

///|
pub async fn MilkyClient::set_group_member_special_title(
  self : MilkyClient,
  group_id : String,
  user_id : String,
  special_title : String,
) -> Unit raise MilkyError {
  let _ = self.request(
    "set_group_member_special_title",
    mk_obj([
      ("group_id", jid(group_id)),
      ("user_id", jid(user_id)),
      ("special_title", jstr(special_title)),
    ]),
  )
}

///|
pub async fn MilkyClient::set_group_member_admin(
  self : MilkyClient,
  group_id : String,
  user_id : String,
  is_set~ : Bool = true,
) -> Unit raise MilkyError {
  let _ = self.request(
    "set_group_member_admin",
    mk_obj([
      ("group_id", jid(group_id)),
      ("user_id", jid(user_id)),
      ("is_set", jbool(is_set)),
    ]),
  )
}

///|
pub async fn MilkyClient::set_group_member_mute(
  self : MilkyClient,
  group_id : String,
  user_id : String,
  duration~ : Int64 = 0,
) -> Unit raise MilkyError {
  let _ = self.request(
    "set_group_member_mute",
    mk_obj([
      ("group_id", jid(group_id)),
      ("user_id", jid(user_id)),
      ("duration", jint(duration)),
    ]),
  )
}

///|
pub async fn MilkyClient::set_group_whole_mute(
  self : MilkyClient,
  group_id : String,
  is_mute~ : Bool = true,
) -> Unit raise MilkyError {
  let _ = self.request(
    "set_group_whole_mute",
    mk_obj([("group_id", jid(group_id)), ("is_mute", jbool(is_mute))]),
  )
}

///|
pub async fn MilkyClient::kick_group_member(
  self : MilkyClient,
  group_id : String,
  user_id : String,
  reject_add_request~ : Bool = false,
) -> Unit raise MilkyError {
  let _ = self.request(
    "kick_group_member",
    mk_obj([
      ("group_id", jid(group_id)),
      ("user_id", jid(user_id)),
      ("reject_add_request", jbool(reject_add_request)),
    ]),
  )
}

///|
pub async fn MilkyClient::get_group_announcements(
  self : MilkyClient,
  group_id : String,
) -> Array[GroupAnnouncementEntity] raise MilkyError {
  let data = self.request(
    "get_group_announcements",
    mk_obj([("group_id", jid(group_id))]),
  )
  let out : Array[GroupAnnouncementEntity] = []
  for item in json_array(data, "announcements") {
    out.push(GroupAnnouncementEntity::from_json(item))
  }
  out
}

///|
pub async fn MilkyClient::send_group_announcement(
  self : MilkyClient,
  group_id : String,
  content : String,
  image_uri~ : String = "",
) -> Unit raise MilkyError {
  let params : Array[(String, Json)] = [
    ("group_id", jid(group_id)),
    ("content", jstr(content)),
  ]
  if image_uri != "" {
    params.push(("image_uri", jstr(image_uri)))
  }
  let _ = self.request("send_group_announcement", mk_obj(params))
}

///|
pub async fn MilkyClient::delete_group_announcement(
  self : MilkyClient,
  group_id : String,
  announcement_id : String,
) -> Unit raise MilkyError {
  let _ = self.request(
    "delete_group_announcement",
    mk_obj([
      ("group_id", jid(group_id)),
      ("announcement_id", jstr(announcement_id)),
    ]),
  )
}

///|
pub async fn MilkyClient::get_group_essence_messages(
  self : MilkyClient,
  group_id : String,
  page_index : Int64,
  page_size : Int64,
) -> (Array[GroupEssenceMessage], Bool) raise MilkyError {
  let data = self.request(
    "get_group_essence_messages",
    mk_obj([
      ("group_id", jid(group_id)),
      ("page_index", jint(page_index)),
      ("page_size", jint(page_size)),
    ]),
  )
  let out : Array[GroupEssenceMessage] = []
  for item in json_array(data, "messages") {
    out.push({
      group_id: json_str(item, "group_id"),
      message_seq: json_str(item, "message_seq"),
      message_time: json_int(item, "message_time"),
      sender_id: json_str(item, "sender_id"),
      sender_name: json_str(item, "sender_name"),
      operator_id: json_str(item, "operator_id"),
      operator_name: json_str(item, "operator_name"),
      operation_time: json_int(item, "operation_time"),
      segments: parse_segments(json_array(item, "segments")),
    })
  }
  (out, json_bool(data, "is_end"))
}

///|
pub async fn MilkyClient::set_group_essence_message(
  self : MilkyClient,
  group_id : String,
  message_seq : String,
  is_set~ : Bool = true,
) -> Unit raise MilkyError {
  let _ = self.request(
    "set_group_essence_message",
    mk_obj([
      ("group_id", jid(group_id)),
      ("message_seq", jid(message_seq)),
      ("is_set", jbool(is_set)),
    ]),
  )
}

///|
pub async fn MilkyClient::quit_group(
  self : MilkyClient,
  group_id : String,
) -> Unit raise MilkyError {
  let _ = self.request("quit_group", mk_obj([("group_id", jid(group_id))]))
}

///|
pub async fn MilkyClient::send_group_message_reaction(
  self : MilkyClient,
  group_id : String,
  message_seq : String,
  reaction : String,
  is_add~ : Bool = true,
) -> Unit raise MilkyError {
  let _ = self.request(
    "send_group_message_reaction",
    mk_obj([
      ("group_id", jid(group_id)),
      ("message_seq", jid(message_seq)),
      ("reaction", jstr(reaction)),
      ("is_add", jbool(is_add)),
    ]),
  )
}

///|
pub async fn MilkyClient::send_group_nudge(
  self : MilkyClient,
  group_id : String,
  user_id : String,
) -> Unit raise MilkyError {
  let _ = self.request(
    "send_group_nudge",
    mk_obj([("group_id", jid(group_id)), ("user_id", jid(user_id))]),
  )
}

///|
pub async fn MilkyClient::get_group_notifications(
  self : MilkyClient,
  start_notification_seq~ : String = "",
  is_filtered~ : Bool = false,
  limit~ : Int64 = 20,
) -> (Array[GroupNotification], String) raise MilkyError {
  let params : Array[(String, Json)] = [
    ("is_filtered", jbool(is_filtered)),
    ("limit", jint(limit)),
  ]
  if start_notification_seq != "" {
    params.push(("start_notification_seq", jid(start_notification_seq)))
  }
  let data = self.request("get_group_notifications", mk_obj(params))
  let out : Array[GroupNotification] = []
  for item in json_array(data, "notifications") {
    match GroupNotification::parse(item) {
      Some(value) => out.push(value)
      None => ()
    }
  }
  (out, json_str(data, "next_notification_seq"))
}

///|
pub async fn MilkyClient::accept_group_request(
  self : MilkyClient,
  notification_seq : String,
  notification_type : NotificationType,
  group_id : String,
  is_filtered~ : Bool = false,
) -> Unit raise MilkyError {
  let _ = self.request(
    "accept_group_request",
    mk_obj([
      ("notification_seq", jid(notification_seq)),
      ("notification_type", jstr(notification_type.to_string())),
      ("group_id", jid(group_id)),
      ("is_filtered", jbool(is_filtered)),
    ]),
  )
}

///|
pub async fn MilkyClient::reject_group_request(
  self : MilkyClient,
  notification_seq : String,
  notification_type : NotificationType,
  group_id : String,
  is_filtered~ : Bool = false,
  reason~ : String = "",
) -> Unit raise MilkyError {
  let params : Array[(String, Json)] = [
    ("notification_seq", jid(notification_seq)),
    ("notification_type", jstr(notification_type.to_string())),
    ("group_id", jid(group_id)),
    ("is_filtered", jbool(is_filtered)),
  ]
  if reason != "" {
    params.push(("reason", jstr(reason)))
  }
  let _ = self.request("reject_group_request", mk_obj(params))
}

///|
pub async fn MilkyClient::accept_group_invitation(
  self : MilkyClient,
  group_id : String,
  invitation_seq : String,
) -> Unit raise MilkyError {
  let _ = self.request(
    "accept_group_invitation",
    mk_obj([
      ("group_id", jid(group_id)),
      ("invitation_seq", jid(invitation_seq)),
    ]),
  )
}

///|
pub async fn MilkyClient::reject_group_invitation(
  self : MilkyClient,
  group_id : String,
  invitation_seq : String,
) -> Unit raise MilkyError {
  let _ = self.request(
    "reject_group_invitation",
    mk_obj([
      ("group_id", jid(group_id)),
      ("invitation_seq", jid(invitation_seq)),
    ]),
  )
}

// ── 文件 API ───────────────────────────────────────────────────────────

///|
pub async fn MilkyClient::upload_private_file(
  self : MilkyClient,
  user_id : String,
  file_uri : String,
  file_name : String,
) -> UploadFileResult raise MilkyError {
  let data = self.request(
    "upload_private_file",
    mk_obj([
      ("user_id", jid(user_id)),
      ("file_uri", jstr(file_uri)),
      ("file_name", jstr(file_name)),
    ]),
  )
  { file_id: json_str(data, "file_id"), }
}

///|
pub async fn MilkyClient::upload_group_file(
  self : MilkyClient,
  group_id : String,
  file_uri : String,
  file_name : String,
  parent_folder_id~ : String = "/",
) -> UploadFileResult raise MilkyError {
  let data = self.request(
    "upload_group_file",
    mk_obj([
      ("group_id", jid(group_id)),
      ("file_uri", jstr(file_uri)),
      ("file_name", jstr(file_name)),
      ("parent_folder_id", jstr(parent_folder_id)),
    ]),
  )
  { file_id: json_str(data, "file_id"), }
}

///|
pub async fn MilkyClient::get_private_file_download_url(
  self : MilkyClient,
  user_id : String,
  file_id : String,
  file_hash : String,
) -> FileDownloadUrl raise MilkyError {
  let data = self.request(
    "get_private_file_download_url",
    mk_obj([
      ("user_id", jid(user_id)),
      ("file_id", jstr(file_id)),
      ("file_hash", jstr(file_hash)),
    ]),
  )
  { download_url: json_str(data, "download_url"), }
}

///|
pub async fn MilkyClient::get_group_file_download_url(
  self : MilkyClient,
  group_id : String,
  file_id : String,
) -> FileDownloadUrl raise MilkyError {
  let data = self.request(
    "get_group_file_download_url",
    mk_obj([("group_id", jid(group_id)), ("file_id", jstr(file_id))]),
  )
  { download_url: json_str(data, "download_url"), }
}

///|
pub async fn MilkyClient::get_group_files(
  self : MilkyClient,
  group_id : String,
  parent_folder_id~ : String = "/",
) -> (Array[GroupFileEntity], Array[GroupFolderEntity]) raise MilkyError {
  let data = self.request(
    "get_group_files",
    mk_obj([
      ("group_id", jid(group_id)),
      ("parent_folder_id", jstr(parent_folder_id)),
    ]),
  )
  let files : Array[GroupFileEntity] = []
  for item in json_array(data, "files") {
    files.push(GroupFileEntity::from_json(item))
  }
  let folders : Array[GroupFolderEntity] = []
  for item in json_array(data, "folders") {
    folders.push(GroupFolderEntity::from_json(item))
  }
  (files, folders)
}

///|
pub async fn MilkyClient::move_group_file(
  self : MilkyClient,
  group_id : String,
  file_id : String,
  parent_folder_id~ : String = "/",
  target_folder_id~ : String = "/",
) -> Unit raise MilkyError {
  let _ = self.request(
    "move_group_file",
    mk_obj([
      ("group_id", jid(group_id)),
      ("file_id", jstr(file_id)),
      ("parent_folder_id", jstr(parent_folder_id)),
      ("target_folder_id", jstr(target_folder_id)),
    ]),
  )
}

///|
pub async fn MilkyClient::rename_group_file(
  self : MilkyClient,
  group_id : String,
  file_id : String,
  new_file_name : String,
  parent_folder_id~ : String = "/",
) -> Unit raise MilkyError {
  let _ = self.request(
    "rename_group_file",
    mk_obj([
      ("group_id", jid(group_id)),
      ("file_id", jstr(file_id)),
      ("new_file_name", jstr(new_file_name)),
      ("parent_folder_id", jstr(parent_folder_id)),
    ]),
  )
}

///|
pub async fn MilkyClient::delete_group_file(
  self : MilkyClient,
  group_id : String,
  file_id : String,
) -> Unit raise MilkyError {
  let _ = self.request(
    "delete_group_file",
    mk_obj([("group_id", jid(group_id)), ("file_id", jstr(file_id))]),
  )
}

///|
pub async fn MilkyClient::create_group_folder(
  self : MilkyClient,
  group_id : String,
  folder_name : String,
) -> CreateFolderResult raise MilkyError {
  let data = self.request(
    "create_group_folder",
    mk_obj([("group_id", jid(group_id)), ("folder_name", jstr(folder_name))]),
  )
  { folder_id: json_str(data, "folder_id"), }
}

///|
pub async fn MilkyClient::rename_group_folder(
  self : MilkyClient,
  group_id : String,
  folder_id : String,
  new_folder_name : String,
) -> Unit raise MilkyError {
  let _ = self.request(
    "rename_group_folder",
    mk_obj([
      ("group_id", jid(group_id)),
      ("folder_id", jstr(folder_id)),
      ("new_folder_name", jstr(new_folder_name)),
    ]),
  )
}

///|
pub async fn MilkyClient::delete_group_folder(
  self : MilkyClient,
  group_id : String,
  folder_id : String,
) -> Unit raise MilkyError {
  let _ = self.request(
    "delete_group_folder",
    mk_obj([("group_id", jid(group_id)), ("folder_id", jstr(folder_id))]),
  )
}

// ── 同步入口（等价 Python 的 MilkyClient 同步语义）────────────────────

///|
/// 在独立事件循环里执行一段 async 客户端逻辑（Python 同步客户端的等价入口）。
pub fn run_sync(main : async () -> Unit) -> Unit {
  @async.run_async_main(main)
}
