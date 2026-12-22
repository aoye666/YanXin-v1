// ── Milky SDK 模型层（MoonBit）────────────────────────────────────────
//
// 对齐 `notnotype/milky-python-sdk` 的 `milky/models.py`：
// 枚举、实体、入站/出站消息段、消息、群通知、API 响应模型，以及 message2text。
//
// 约定：
//   · QQ 号 / message_seq / file_id 等 id 一律用 String（Python 侧是 int，
//     MoonBit 侧用字符串避免 Int32 截断；JSON 编码时按需转回数字或字符串）。
//   · 这个文件是纯模型，不做任何网络 I/O。

// ── 通用 JSON 工具 ─────────────────────────────────────────────────────

///|
pub fn json_parse(text : String) -> Json {
  @json.parse(text) catch {
    _ => Json::null()
  }
}

///|
pub fn json_str(value : Json, key : String) -> String {
  match value {
    Object(map) =>
      match map.get(key) {
        Some(String(text)) => text
        Some(Number(number, ..)) => number.to_string()
        _ => ""
      }
    _ => ""
  }
}

///|
pub fn json_int(value : Json, key : String) -> Int64 {
  match value {
    Object(map) =>
      match map.get(key) {
        Some(Number(number, ..)) => number.to_int64()
        Some(String(text)) =>
          @string.parse_double(text).to_int64() catch {
            _ => 0L
          }
        _ => 0L
      }
    _ => 0L
  }
}

///|
pub fn json_bool(value : Json, key : String) -> Bool {
  match value {
    Object(map) =>
      match map.get(key) {
        Some(True) => true
        _ => false
      }
    _ => false
  }
}

///|
pub fn json_array(value : Json, key : String) -> Array[Json] {
  match value {
    Object(map) =>
      match map.get(key) {
        Some(Array(items)) => items
        _ => []
      }
    _ => []
  }
}

///|
pub fn json_obj(value : Json, key : String) -> Json {
  match value {
    Object(map) =>
      match map.get(key) {
        Some(item) => item
        None => Json::null()
      }
    _ => Json::null()
  }
}

// ── 枚举（对应 models.py 的 Enum）────────────────────────────────────

///|
pub(all) enum Sex {
  Male
  Female
  Unknown
}

///|
pub fn Sex::to_string(self : Sex) -> String {
  match self {
    Male => "male"
    Female => "female"
    Unknown => "unknown"
  }
}

///|
pub fn Sex::from_string(value : String) -> Sex {
  match value {
    "male" => Male
    "female" => Female
    _ => Unknown
  }
}

///|
pub(all) enum Role {
  Owner
  Admin
  Member
}

///|
pub fn Role::to_string(self : Role) -> String {
  match self {
    Owner => "owner"
    Admin => "admin"
    Member => "member"
  }
}

///|
pub fn Role::from_string(value : String) -> Role {
  match value {
    "owner" => Owner
    "admin" => Admin
    _ => Member
  }
}

///|
pub(all) enum MessageScene {
  Friend
  Group
  Temp
}

///|
pub fn MessageScene::to_string(self : MessageScene) -> String {
  match self {
    Friend => "friend"
    Group => "group"
    Temp => "temp"
  }
}

///|
pub fn MessageScene::from_string(value : String) -> MessageScene {
  match value {
    "group" => Group
    "temp" => Temp
    _ => Friend
  }
}

///|
pub(all) enum ImageSubType {
  Normal
  Sticker
}

///|
pub fn ImageSubType::to_string(self : ImageSubType) -> String {
  match self {
    Normal => "normal"
    Sticker => "sticker"
  }
}

///|
pub fn ImageSubType::from_string(value : String) -> ImageSubType {
  match value {
    "sticker" => Sticker
    _ => Normal
  }
}

///|
pub(all) enum RequestState {
  Pending
  Accepted
  Rejected
  Ignored
}

///|
pub fn RequestState::to_string(self : RequestState) -> String {
  match self {
    Pending => "pending"
    Accepted => "accepted"
    Rejected => "rejected"
    Ignored => "ignored"
  }
}

///|
pub fn RequestState::from_string(value : String) -> RequestState {
  match value {
    "accepted" => Accepted
    "rejected" => Rejected
    "ignored" => Ignored
    _ => Pending
  }
}

///|
pub(all) enum NotificationType {
  JoinRequest
  InvitedJoinRequest
}

///|
pub fn NotificationType::to_string(self : NotificationType) -> String {
  match self {
    JoinRequest => "join_request"
    InvitedJoinRequest => "invited_join_request"
  }
}

///|
/// 事件类型（与 models.py 的 EventType 完全一致）。
pub(all) enum EventType {
  MessageReceive
  MessageRecall
  FriendRequest
  FriendNudge
  FriendFileUpload
  GroupJoinRequest
  GroupInvitedJoinRequest
  GroupInvitation
  GroupAdminChange
  GroupMemberIncrease
  GroupMemberDecrease
  GroupNameChange
  GroupEssenceMessageChange
  GroupMessageReaction
  GroupMute
  GroupWholeMute
  GroupNudge
  GroupFileUpload
  BotOffline
}

///|
pub fn EventType::to_string(self : EventType) -> String {
  match self {
    MessageReceive => "message_receive"
    MessageRecall => "message_recall"
    FriendRequest => "friend_request"
    FriendNudge => "friend_nudge"
    FriendFileUpload => "friend_file_upload"
    GroupJoinRequest => "group_join_request"
    GroupInvitedJoinRequest => "group_invited_join_request"
    GroupInvitation => "group_invitation"
    GroupAdminChange => "group_admin_change"
    GroupMemberIncrease => "group_member_increase"
    GroupMemberDecrease => "group_member_decrease"
    GroupNameChange => "group_name_change"
    GroupEssenceMessageChange => "group_essence_message_change"
    GroupMessageReaction => "group_message_reaction"
    GroupMute => "group_mute"
    GroupWholeMute => "group_whole_mute"
    GroupNudge => "group_nudge"
    GroupFileUpload => "group_file_upload"
    BotOffline => "bot_offline"
  }
}

///|
pub fn EventType::from_string(value : String) -> EventType? {
  match value {
    "message_receive" => Some(MessageReceive)
    "message_recall" => Some(MessageRecall)
    "friend_request" => Some(FriendRequest)
    "friend_nudge" => Some(FriendNudge)
    "friend_file_upload" => Some(FriendFileUpload)
    "group_join_request" => Some(GroupJoinRequest)
    "group_invited_join_request" => Some(GroupInvitedJoinRequest)
    "group_invitation" => Some(GroupInvitation)
    "group_admin_change" => Some(GroupAdminChange)
    "group_member_increase" => Some(GroupMemberIncrease)
    "group_member_decrease" => Some(GroupMemberDecrease)
    "group_name_change" => Some(GroupNameChange)
    "group_essence_message_change" => Some(GroupEssenceMessageChange)
    "group_message_reaction" => Some(GroupMessageReaction)
    "group_mute" => Some(GroupMute)
    "group_whole_mute" => Some(GroupWholeMute)
    "group_nudge" => Some(GroupNudge)
    "group_file_upload" => Some(GroupFileUpload)
    "bot_offline" => Some(BotOffline)
    _ => None
  }
}

// ── 实体（对应 models.py 的 Entities）────────────────────────────────

///|
pub(all) struct FriendCategoryEntity {
  category_id : String
  category_name : String
}

///|
pub fn FriendCategoryEntity::from_json(value : Json) -> FriendCategoryEntity {
  {
    category_id: json_str(value, "category_id"),
    category_name: json_str(value, "category_name"),
  }
}

///|
pub(all) struct FriendEntity {
  user_id : String
  nickname : String
  sex : Sex
  qid : String
  remark : String
  category : FriendCategoryEntity
}

///|
pub fn FriendEntity::from_json(value : Json) -> FriendEntity {
  {
    user_id: json_str(value, "user_id"),
    nickname: json_str(value, "nickname"),
    sex: Sex::from_string(json_str(value, "sex")),
    qid: json_str(value, "qid"),
    remark: json_str(value, "remark"),
    category: FriendCategoryEntity::from_json(json_obj(value, "category")),
  }
}

///|
pub(all) struct GroupEntity {
  group_id : String
  group_name : String
  member_count : Int64
  max_member_count : Int64
}

///|
pub fn GroupEntity::from_json(value : Json) -> GroupEntity {
  {
    group_id: json_str(value, "group_id"),
    group_name: json_str(value, "group_name"),
    member_count: json_int(value, "member_count"),
    max_member_count: json_int(value, "max_member_count"),
  }
}

///|
pub(all) struct GroupMemberEntity {
  user_id : String
  nickname : String
  sex : Sex
  group_id : String
  card : String
  title : String
  level : Int64
  role : Role
  join_time : Int64
  last_sent_time : Int64
  shut_up_end_time : Int64?
}

///|
pub fn GroupMemberEntity::from_json(value : Json) -> GroupMemberEntity {
  {
    user_id: json_str(value, "user_id"),
    nickname: json_str(value, "nickname"),
    sex: Sex::from_string(json_str(value, "sex")),
    group_id: json_str(value, "group_id"),
    card: json_str(value, "card"),
    title: json_str(value, "title"),
    level: json_int(value, "level"),
    role: Role::from_string(json_str(value, "role")),
    join_time: json_int(value, "join_time"),
    last_sent_time: json_int(value, "last_sent_time"),
    shut_up_end_time: Some(json_int(value, "shut_up_end_time")),
  }
}

///|
pub(all) struct GroupAnnouncementEntity {
  group_id : String
  announcement_id : String
  user_id : String
  time : Int64
  content : String
  image_url : String
}

///|
pub fn GroupAnnouncementEntity::from_json(
  value : Json,
) -> GroupAnnouncementEntity {
  {
    group_id: json_str(value, "group_id"),
    announcement_id: json_str(value, "announcement_id"),
    user_id: json_str(value, "user_id"),
    time: json_int(value, "time"),
    content: json_str(value, "content"),
    image_url: json_str(value, "image_url"),
  }
}

///|
pub(all) struct GroupFileEntity {
  group_id : String
  file_id : String
  file_name : String
  parent_folder_id : String
  file_size : Int64
  uploaded_time : Int64
  expire_time : Int64?
  uploader_id : String
  downloaded_times : Int64
}

///|
pub fn GroupFileEntity::from_json(value : Json) -> GroupFileEntity {
  {
    group_id: json_str(value, "group_id"),
    file_id: json_str(value, "file_id"),
    file_name: json_str(value, "file_name"),
    parent_folder_id: json_str(value, "parent_folder_id"),
    file_size: json_int(value, "file_size"),
    uploaded_time: json_int(value, "uploaded_time"),
    expire_time: Some(json_int(value, "expire_time")),
    uploader_id: json_str(value, "uploader_id"),
    downloaded_times: json_int(value, "downloaded_times"),
  }
}

///|
pub(all) struct GroupFolderEntity {
  group_id : String
  folder_id : String
  parent_folder_id : String
  folder_name : String
  created_time : Int64
  last_modified_time : Int64
  creator_id : String
  file_count : Int64
}

///|
pub fn GroupFolderEntity::from_json(value : Json) -> GroupFolderEntity {
  {
    group_id: json_str(value, "group_id"),
    folder_id: json_str(value, "folder_id"),
    parent_folder_id: json_str(value, "parent_folder_id"),
    folder_name: json_str(value, "folder_name"),
    created_time: json_int(value, "created_time"),
    last_modified_time: json_int(value, "last_modified_time"),
    creator_id: json_str(value, "creator_id"),
    file_count: json_int(value, "file_count"),
  }
}

///|
pub(all) struct FriendRequest {
  time : Int64
  initiator_id : String
  initiator_uid : String
  target_user_id : String
  target_user_uid : String
  state : RequestState
  comment : String
  via : String
  is_filtered : Bool
}

///|
pub fn FriendRequest::from_json(value : Json) -> FriendRequest {
  {
    time: json_int(value, "time"),
    initiator_id: json_str(value, "initiator_id"),
    initiator_uid: json_str(value, "initiator_uid"),
    target_user_id: json_str(value, "target_user_id"),
    target_user_uid: json_str(value, "target_user_uid"),
    state: RequestState::from_string(json_str(value, "state")),
    comment: json_str(value, "comment"),
    via: json_str(value, "via"),
    is_filtered: json_bool(value, "is_filtered"),
  }
}

// ── 消息段（对应 models.py 的 IncomingSegment / OutgoingSegment）────

///|
/// 入站消息段：13 种，与 models.py 的 IncomingSegment 一一对应。
pub(all) enum IncomingSegment {
  Text(String)
  Mention(String)
  MentionAll
  Face(String)
  Reply(Int64)
  Image(String, String, Int64, Int64, String, ImageSubType)
  Record(String, String, Int64)
  Video(String, String, Int64, Int64, Int64)
  File(String, String, Int64, String)
  Forward(String)
  MarketFace(String)
  LightApp(String, String)
  Xml(Int64, String)
}

///|
pub fn IncomingSegment::from_json(value : Json) -> IncomingSegment {
  let kind = json_str(value, "type")
  let data = json_obj(value, "data")
  match kind {
    "text" => Text(json_str(data, "text"))
    "mention" => Mention(json_str(data, "user_id"))
    "mention_all" => MentionAll
    "face" => Face(json_str(data, "face_id"))
    "reply" => Reply(json_int(data, "message_seq"))
    "image" =>
      Image(
        json_str(data, "resource_id"),
        json_str(data, "temp_url"),
        json_int(data, "width"),
        json_int(data, "height"),
        json_str(data, "summary"),
        ImageSubType::from_string(json_str(data, "sub_type")),
      )
    "record" =>
      Record(
        json_str(data, "resource_id"),
        json_str(data, "temp_url"),
        json_int(data, "duration"),
      )
    "video" =>
      Video(
        json_str(data, "resource_id"),
        json_str(data, "temp_url"),
        json_int(data, "width"),
        json_int(data, "height"),
        json_int(data, "duration"),
      )
    "file" =>
      File(
        json_str(data, "file_id"),
        json_str(data, "file_name"),
        json_int(data, "file_size"),
        json_str(data, "file_hash"),
      )
    "forward" => Forward(json_str(data, "forward_id"))
    "market_face" => MarketFace(json_str(data, "url"))
    "light_app" =>
      LightApp(json_str(data, "app_name"), json_str(data, "json_payload"))
    "xml" => Xml(json_int(data, "service_id"), json_str(data, "xml_payload"))
    _ => Text("[" + kind + "]")
  }
}

///|
pub fn IncomingSegment::to_json(self : IncomingSegment) -> Json {
  match self {
    Text(text) =>
      Json::object({
        "type": Json::string("text"),
        "data": Json::object({ "text": Json::string(text) }),
      })
    Mention(user_id) =>
      Json::object({
        "type": Json::string("mention"),
        "data": Json::object({ "user_id": Json::string(user_id) }),
      })
    MentionAll =>
      Json::object({
        "type": Json::string("mention_all"),
        "data": Json::object({}),
      })
    Face(face_id) =>
      Json::object({
        "type": Json::string("face"),
        "data": Json::object({ "face_id": Json::string(face_id) }),
      })
    Reply(message_seq) =>
      Json::object({
        "type": Json::string("reply"),
        "data": Json::object({
          "message_seq": Json::number(message_seq.to_double()),
        }),
      })
    Image(resource_id, temp_url, width, height, summary, sub_type) =>
      Json::object({
        "type": Json::string("image"),
        "data": Json::object({
          "resource_id": Json::string(resource_id),
          "temp_url": Json::string(temp_url),
          "width": Json::number(width.to_double()),
          "height": Json::number(height.to_double()),
          "summary": Json::string(summary),
          "sub_type": Json::string(sub_type.to_string()),
        }),
      })
    Record(resource_id, temp_url, duration) =>
      Json::object({
        "type": Json::string("record"),
        "data": Json::object({
          "resource_id": Json::string(resource_id),
          "temp_url": Json::string(temp_url),
          "duration": Json::number(duration.to_double()),
        }),
      })
    Video(resource_id, temp_url, width, height, duration) =>
      Json::object({
        "type": Json::string("video"),
        "data": Json::object({
          "resource_id": Json::string(resource_id),
          "temp_url": Json::string(temp_url),
          "width": Json::number(width.to_double()),
          "height": Json::number(height.to_double()),
          "duration": Json::number(duration.to_double()),
        }),
      })
    File(file_id, file_name, file_size, file_hash) =>
      Json::object({
        "type": Json::string("file"),
        "data": Json::object({
          "file_id": Json::string(file_id),
          "file_name": Json::string(file_name),
          "file_size": Json::number(file_size.to_double()),
          "file_hash": Json::string(file_hash),
        }),
      })
    Forward(forward_id) =>
      Json::object({
        "type": Json::string("forward"),
        "data": Json::object({ "forward_id": Json::string(forward_id) }),
      })
    MarketFace(url) =>
      Json::object({
        "type": Json::string("market_face"),
        "data": Json::object({ "url": Json::string(url) }),
      })
    LightApp(app_name, json_payload) =>
      Json::object({
        "type": Json::string("light_app"),
        "data": Json::object({
          "app_name": Json::string(app_name),
          "json_payload": Json::string(json_payload),
        }),
      })
    Xml(service_id, xml_payload) =>
      Json::object({
        "type": Json::string("xml"),
        "data": Json::object({
          "service_id": Json::number(service_id.to_double()),
          "xml_payload": Json::string(xml_payload),
        }),
      })
  }
}

///|
/// 出站消息段：9 种，与 models.py 的 OutgoingSegment 一一对应。
pub(all) enum OutgoingSegment {
  Text(String)
  Mention(String)
  MentionAll
  Face(String)
  Reply(Int64)
  Image(String, String, ImageSubType)
  Record(String)
  Video(String, String)
  Forward(Array[OutgoingForwardedMessage])
}

///|
pub(all) struct OutgoingForwardedMessage {
  user_id : String
  sender_name : String
  segments : Array[OutgoingSegment]
}

///|
pub fn OutgoingSegment::to_json(self : OutgoingSegment) -> Json {
  match self {
    Text(text) =>
      Json::object({
        "type": Json::string("text"),
        "data": Json::object({ "text": Json::string(text) }),
      })
    Mention(user_id) =>
      Json::object({
        "type": Json::string("mention"),
        "data": Json::object({ "user_id": Json::string(user_id) }),
      })
    MentionAll =>
      Json::object({
        "type": Json::string("mention_all"),
        "data": Json::object({}),
      })
    Face(face_id) =>
      Json::object({
        "type": Json::string("face"),
        "data": Json::object({ "face_id": Json::string(face_id) }),
      })
    Reply(message_seq) =>
      Json::object({
        "type": Json::string("reply"),
        "data": Json::object({
          "message_seq": Json::number(message_seq.to_double()),
        }),
      })
    Image(uri, summary, sub_type) =>
      Json::object({
        "type": Json::string("image"),
        "data": Json::object({
          "uri": Json::string(uri),
          "summary": Json::string(summary),
          "sub_type": Json::string(sub_type.to_string()),
        }),
      })
    Record(uri) =>
      Json::object({
        "type": Json::string("record"),
        "data": Json::object({ "uri": Json::string(uri) }),
      })
    Video(uri, thumb_uri) =>
      Json::object({
        "type": Json::string("video"),
        "data": Json::object({
          "uri": Json::string(uri),
          "thumb_uri": Json::string(thumb_uri),
        }),
      })
    Forward(messages) => {
      let out : Array[Json] = []
      for message in messages {
        let segments : Array[Json] = []
        for segment in message.segments {
          segments.push(segment.to_json())
        }
        out.push(
          Json::object({
            "user_id": Json::string(message.user_id),
            "sender_name": Json::string(message.sender_name),
            "segments": Json::array(segments),
          }),
        )
      }
      Json::object({
        "type": Json::string("forward"),
        "data": Json::object({ "messages": Json::array(out) }),
      })
    }
  }
}

///|
pub fn outgoing_segments_to_json(segments : Array[OutgoingSegment]) -> Json {
  let out : Array[Json] = []
  for segment in segments {
    out.push(segment.to_json())
  }
  Json::array(out)
}

// ── 消息（对应 models.py 的 FriendMessage / GroupMessage / TempMessage）─

///|
pub(all) struct FriendMessage {
  message_scene : MessageScene
  peer_id : String
  message_seq : String
  sender_id : String
  time : Int64
  segments : Array[IncomingSegment]
  friend : FriendEntity
}

///|
pub(all) struct GroupMessage {
  message_scene : MessageScene
  peer_id : String
  message_seq : String
  sender_id : String
  time : Int64
  segments : Array[IncomingSegment]
  group : GroupEntity
  group_member : GroupMemberEntity
}

///|
pub(all) struct TempMessage {
  message_scene : MessageScene
  peer_id : String
  message_seq : String
  sender_id : String
  time : Int64
  segments : Array[IncomingSegment]
  group : GroupEntity?
}

///|
pub(all) enum IncomingMessage {
  FriendMsg(FriendMessage)
  GroupMsg(GroupMessage)
  TempMsg(TempMessage)
}

///|
pub fn IncomingMessage::parse(value : Json) -> IncomingMessage {
  let scene = json_str(value, "message_scene")
  match scene {
    "group" =>
      GroupMsg({
        message_scene: Group,
        peer_id: json_str(value, "peer_id"),
        message_seq: json_str(value, "message_seq"),
        sender_id: json_str(value, "sender_id"),
        time: json_int(value, "time"),
        segments: parse_segments(json_array(value, "segments")),
        group: GroupEntity::from_json(json_obj(value, "group")),
        group_member: GroupMemberEntity::from_json(
          json_obj(value, "group_member"),
        ),
      })
    "temp" =>
      TempMsg({
        message_scene: Temp,
        peer_id: json_str(value, "peer_id"),
        message_seq: json_str(value, "message_seq"),
        sender_id: json_str(value, "sender_id"),
        time: json_int(value, "time"),
        segments: parse_segments(json_array(value, "segments")),
        group: None,
      })
    _ =>
      FriendMsg({
        message_scene: Friend,
        peer_id: json_str(value, "peer_id"),
        message_seq: json_str(value, "message_seq"),
        sender_id: json_str(value, "sender_id"),
        time: json_int(value, "time"),
        segments: parse_segments(json_array(value, "segments")),
        friend: FriendEntity::from_json(json_obj(value, "friend")),
      })
  }
}

///|
pub fn parse_segments(items : Array[Json]) -> Array[IncomingSegment] {
  let out : Array[IncomingSegment] = []
  for item in items {
    out.push(IncomingSegment::from_json(item))
  }
  out
}

///|
/// 等价 Python SDK 的 `message2text`：段 → 文本，输出格式与 Python 完全一致。
///
/// 逐段：`text` 原样、`[at:<id>]`、`[at:all]`、`[face:<id>]`、`[image]`、
/// `[record]`、`[video]`、`[file:<name>]`、`[reply:<seq>]`、`[forward]`，
/// 其余类型输出 `[<type>]`。
pub fn message2text(segments : Array[IncomingSegment]) -> String {
  let builder = StringBuilder()
  for segment in segments {
    builder.write_string(segment_to_text(segment))
  }
  builder.to_string()
}

///|
/// 单个入站段的文本（Python `message2text(seg)` 的等价物）。
pub fn segment_to_text(segment : IncomingSegment) -> String {
  match segment {
    Text(text) => text
    Mention(user_id) => "[at:" + user_id + "]"
    MentionAll => "[at:all]"
    Face(face_id) => "[face:" + face_id + "]"
    Reply(message_seq) => "[reply:" + message_seq.to_string() + "]"
    Image(_, _, _, _, _, _) => "[image]"
    Record(_, _, _) => "[record]"
    Video(_, _, _, _, _) => "[video]"
    File(_, file_name, _, _) => "[file:" + file_name + "]"
    Forward(_) => "[forward]"
    MarketFace(_) => "[market_face]"
    LightApp(_, _) => "[light_app]"
    Xml(_, _) => "[xml]"
  }
}

///|
/// 带发送者前缀的文本（Python `message2text(event, add_sender=True)`）。
pub fn message2text_with_sender(
  segments : Array[IncomingSegment],
  sender_name : String,
) -> String {
  "[" + sender_name + "]: " + message2text(segments)
}

// ── 群通知（对应 models.py 的 GroupNotification 判别联合）────────────

///|
fn opt_str(value : Json, key : String) -> String? {
  match json_obj(value, key) {
    String(text) => Some(text)
    Number(number, ..) => Some(number.to_string())
    _ => None
  }
}

///|
pub(all) struct GroupJoinRequestNotification {
  group_id : String
  notification_seq : String
  is_filtered : Bool
  initiator_id : String
  state : RequestState
  comment : String
  operator_id : String?
}

///|
pub(all) struct GroupAdminChangeNotification {
  group_id : String
  notification_seq : String
  target_user_id : String
  is_set : Bool
  operator_id : String
}

///|
pub(all) struct GroupMemberKickNotification {
  group_id : String
  notification_seq : String
  target_user_id : String
  operator_id : String
}

///|
pub(all) struct GroupMemberQuitNotification {
  group_id : String
  notification_seq : String
  target_user_id : String
}

///|
pub(all) struct GroupInvitedJoinRequestNotification {
  group_id : String
  notification_seq : String
  initiator_id : String
  target_user_id : String
  state : RequestState
  operator_id : String?
}

///|
/// 群通知的判别联合（按 `type` 字段分派，与 Python 的 discriminator 一致）。
pub(all) enum GroupNotification {
  JoinRequest(GroupJoinRequestNotification)
  AdminChange(GroupAdminChangeNotification)
  MemberKick(GroupMemberKickNotification)
  MemberQuit(GroupMemberQuitNotification)
  InvitedJoinRequest(GroupInvitedJoinRequestNotification)
}

///|
pub fn GroupNotification::parse(value : Json) -> GroupNotification? {
  match json_str(value, "type") {
    "join_request" =>
      Some(
        JoinRequest({
          group_id: json_str(value, "group_id"),
          notification_seq: json_str(value, "notification_seq"),
          is_filtered: json_bool(value, "is_filtered"),
          initiator_id: json_str(value, "initiator_id"),
          state: RequestState::from_string(json_str(value, "state")),
          comment: json_str(value, "comment"),
          operator_id: opt_str(value, "operator_id"),
        }),
      )
    "admin_change" =>
      Some(
        AdminChange({
          group_id: json_str(value, "group_id"),
          notification_seq: json_str(value, "notification_seq"),
          target_user_id: json_str(value, "target_user_id"),
          is_set: json_bool(value, "is_set"),
          operator_id: json_str(value, "operator_id"),
        }),
      )
    "kick" =>
      Some(
        MemberKick({
          group_id: json_str(value, "group_id"),
          notification_seq: json_str(value, "notification_seq"),
          target_user_id: json_str(value, "target_user_id"),
          operator_id: json_str(value, "operator_id"),
        }),
      )
    "quit" =>
      Some(
        MemberQuit({
          group_id: json_str(value, "group_id"),
          notification_seq: json_str(value, "notification_seq"),
          target_user_id: json_str(value, "target_user_id"),
        }),
      )
    "invited_join_request" =>
      Some(
        InvitedJoinRequest({
          group_id: json_str(value, "group_id"),
          notification_seq: json_str(value, "notification_seq"),
          initiator_id: json_str(value, "initiator_id"),
          target_user_id: json_str(value, "target_user_id"),
          state: RequestState::from_string(json_str(value, "state")),
          operator_id: opt_str(value, "operator_id"),
        }),
      )
    _ => None
  }
}

///|
/// 通知的 `type` 字符串。
pub fn GroupNotification::type_string(self : GroupNotification) -> String {
  match self {
    JoinRequest(_) => "join_request"
    AdminChange(_) => "admin_change"
    MemberKick(_) => "kick"
    MemberQuit(_) => "quit"
    InvitedJoinRequest(_) => "invited_join_request"
  }
}

///|
pub fn GroupNotification::group_id(self : GroupNotification) -> String {
  match self {
    JoinRequest(value) => value.group_id
    AdminChange(value) => value.group_id
    MemberKick(value) => value.group_id
    MemberQuit(value) => value.group_id
    InvitedJoinRequest(value) => value.group_id
  }
}

///|
pub fn GroupNotification::notification_seq(self : GroupNotification) -> String {
  match self {
    JoinRequest(value) => value.notification_seq
    AdminChange(value) => value.notification_seq
    MemberKick(value) => value.notification_seq
    MemberQuit(value) => value.notification_seq
    InvitedJoinRequest(value) => value.notification_seq
  }
}

// ── API 响应模型（对应 models.py 的 API Models）─────────────────────

///|
pub(all) struct ApiResponse {
  status : String
  retcode : Int64
  data : Json
  message : String
}

///|
pub fn ApiResponse::parse(value : Json) -> ApiResponse {
  {
    status: json_str(value, "status"),
    retcode: json_int(value, "retcode"),
    data: json_obj(value, "data"),
    message: json_str(value, "message"),
  }
}

///|
pub(all) struct LoginInfo {
  uin : String
  nickname : String
}

///|
pub(all) struct ImplInfo {
  impl_name : String
  impl_version : String
  qq_protocol_version : String
  qq_protocol_type : String
  milky_version : String
}

///|
pub(all) struct UserProfile {
  nickname : String
  qid : String
  age : Int64
  sex : Sex
  remark : String
  bio : String
  level : Int64
  country : String
  city : String
  school : String
}

///|
pub(all) struct SendMessageResult {
  message_seq : String
  time : Int64
}

///|
pub(all) struct ResourceTempUrl {
  url : String
}

///|
pub(all) struct UploadFileResult {
  file_id : String
}

///|
pub(all) struct FileDownloadUrl {
  download_url : String
}

///|
pub(all) struct CreateFolderResult {
  folder_id : String
}

///|
pub(all) struct IncomingForwardedMessage {
  sender_name : String
  avatar_url : String
  time : Int64
  segments : Array[IncomingSegment]
}

///|
pub(all) struct GroupEssenceMessage {
  group_id : String
  message_seq : String
  message_time : Int64
  sender_id : String
  sender_name : String
  operator_id : String
  operator_name : String
  operation_time : Int64
  segments : Array[IncomingSegment]
}

// ── 事件（对应 models.py 的 MilkyEvent / MessageEvent / NoticeEvent / RequestEvent）─

///|
pub(all) struct MilkyEvent {
  event_type : EventType
  data : Json
  time : Int64
  self_id : String
  raw : Json
}

///|
pub fn MilkyEvent::parse(payload : Json) -> MilkyEvent? {
  let event_type = match
    EventType::from_string(json_str(payload, "event_type")) {
    Some(value) => value
    None => return None
  }
  Some({
    event_type,
    data: json_obj(payload, "data"),
    time: json_int(payload, "time"),
    self_id: json_str(payload, "self_id"),
    raw: payload,
  })
}

///|
pub fn MilkyEvent::message(self : MilkyEvent) -> IncomingMessage? {
  if self.event_type.to_string() != "message_receive" {
    return None
  }
  Some(IncomingMessage::parse(self.data))
}

///|
/// Python SDK `parse_incoming_message` 的等价入口。
pub fn parse_incoming_message(value : Json) -> IncomingMessage {
  IncomingMessage::parse(value)
}

///|
/// Python SDK `parse_group_notification` 的等价入口（未知 type 返回 None）。
pub fn parse_group_notification(value : Json) -> GroupNotification? {
  GroupNotification::parse(value)
}

///|
/// Python SDK `message2text(MessageEvent)` 的等价入口。
pub fn message2text_event(event : MilkyEvent) -> String {
  match event.message() {
    Some(message) => message2text(IncomingMessage::segments(message))
    None => ""
  }
}

///|
/// Python SDK `message2text(IncomingMessage)` 的等价入口。
pub fn message2text_message(message : IncomingMessage) -> String {
  message2text(IncomingMessage::segments(message))
}

///|
/// 事件大类（对应 Python 的 MessageEvent / NoticeEvent / RequestEvent）。
pub(all) enum EventCategory {
  MessageCategory
  NoticeCategory
  RequestCategory
}

///|
pub fn EventCategory::to_string(self : EventCategory) -> String {
  match self {
    MessageCategory => "message"
    NoticeCategory => "notice"
    RequestCategory => "request"
  }
}

///|
/// 事件归类：`message_receive` 是消息，好友/入群/邀请是请求，其余是通知。
pub fn MilkyEvent::category(self : MilkyEvent) -> EventCategory {
  match self.event_type {
    MessageReceive => MessageCategory
    FriendRequest
    | GroupJoinRequest
    | GroupInvitedJoinRequest
    | GroupInvitation => RequestCategory
    _ => NoticeCategory
  }
}

///|
/// 发送者的展示名（Python `message2text(add_sender=True)` 的取名规则）：
/// 群成员优先群名片、好友优先备注，临时会话用 QQ 号。
pub fn IncomingMessage::display_name(self : IncomingMessage) -> String {
  match self {
    FriendMsg(value) =>
      if value.friend.remark != "" {
        value.friend.remark
      } else {
        value.friend.nickname
      }
    GroupMsg(value) =>
      if value.group_member.card != "" {
        value.group_member.card
      } else {
        value.group_member.nickname
      }
    TempMsg(value) => value.sender_id
  }
}

///|
/// 带发送者前缀的事件文本（Python `message2text(event, add_sender=True)`）。
pub fn message2text_event_with_sender(event : MilkyEvent) -> String {
  match event.message() {
    Some(message) =>
      message2text_with_sender(
        IncomingMessage::segments(message),
        IncomingMessage::display_name(message),
      )
    None => ""
  }
}
