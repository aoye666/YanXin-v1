///|
/// 群成员画像（在 channel-gateway 的 `group_members` 档案之上补充互动统计）。
///
/// 档案行格式与 `channel-gateway/schema.mbt` 的 `group_members` 表一致：
/// `{channel, group_id, platform_user_id, nickname, first_seen, last_seen}`；
/// 核心通过 `event/dispatch` 或记忆召回把档案交给插件，插件不直连渠道数据库。
pub struct MemberProfile {
  user_id : String
  mut nickname : String
  mut messages : Int32
  mut last_seen_ms : Double
  channel : String
  group_id : String
  mut first_seen_ms : Double
}

///|
pub fn MemberProfile::new(
  user_id : String,
  nickname~ : String = "",
  channel~ : String = "",
  group_id~ : String = "",
) -> MemberProfile {
  {
    user_id,
    nickname,
    messages: 0,
    last_seen_ms: 0.0,
    channel,
    group_id,
    first_seen_ms: 0.0,
  }
}

///|
pub fn MemberProfile::update(
  self : MemberProfile,
  nickname~ : String,
  now_ms~ : Double,
) -> Unit {
  if nickname != "" {
    self.nickname = nickname
  }
  self.messages = self.messages + 1
  self.last_seen_ms = now_ms
}

///|
pub fn MemberProfile::to_json(self : MemberProfile) -> Json {
  Json::object({
    "user_id": Json::string(self.user_id),
    "nickname": Json::string(self.nickname),
    "messages": Json::number(self.messages.to_double()),
    "last_seen_ms": Json::number(self.last_seen_ms),
    "channel": Json::string(self.channel),
    "group_id": Json::string(self.group_id),
    "first_seen_ms": Json::number(self.first_seen_ms),
  })
}

///|
/// 与 channel-gateway `group_members.id` 一致的隔离键：`channel:group_id:user_id`。
pub fn group_key(channel : String, group_id : String, user_id : String) -> String {
  channel + ":" + group_id + ":" + user_id
}

///|
/// 画像的隔离键，确保群成员不跨群合并。
pub fn MemberProfile::key(self : MemberProfile) -> String {
  group_key(self.channel, self.group_id, self.user_id)
}

///|
/// channel-gateway 的时间戳（秒）→ 毫秒；兼容已经是毫秒的值。
fn timestamp_to_ms(value : Json) -> Double {
  match value {
    Number(number, ..) =>
      if number < 1_000_000_000_000.0 {
        number * 1_000.0
      } else {
        number
      }
    _ => 0.0
  }
}

///|
/// 从 channel-gateway 的群成员档案行构造画像；缺少用户 id 返回 `None`。
pub fn MemberProfile::from_gateway_json(
  value : Json,
  now_ms~ : Double = 0.0,
) -> MemberProfile? {
  let channel = @sidecar.json_string(value, "channel")
  let group_id = @sidecar.json_string(value, "group_id")
  let user_id = @sidecar.json_string(value, "platform_user_id")
  let id = if user_id != "" {
    user_id
  } else {
    @sidecar.json_string(value, "user_id")
  }
  guard id != "" else { return None }
  let first_seen = timestamp_to_ms(@sidecar.json_field(value, "first_seen"))
  let last_seen = timestamp_to_ms(@sidecar.json_field(value, "last_seen"))
  Some({
    user_id: id,
    nickname: @sidecar.json_string(value, "nickname"),
    messages: 0,
    last_seen_ms: if last_seen > 0.0 {
      last_seen
    } else {
      now_ms
    },
    channel,
    group_id,
    first_seen_ms: first_seen,
  })
}

///|
/// 用 channel-gateway 档案补充/订正画像：昵称与首次/最近出现时间以档案为准，
/// 本地互动统计（messages）保留，不把两个群的同名用户混在一起。
pub fn MemberProfile::merge_gateway(self : MemberProfile, value : Json) -> Unit {
  let nickname = @sidecar.json_string(value, "nickname")
  if nickname != "" {
    self.nickname = nickname
  }
  let first_seen = timestamp_to_ms(@sidecar.json_field(value, "first_seen"))
  if first_seen > 0.0 {
    self.first_seen_ms = first_seen
  }
  let last_seen = timestamp_to_ms(@sidecar.json_field(value, "last_seen"))
  if last_seen > self.last_seen_ms {
    self.last_seen_ms = last_seen
  }
}

///|
/// 批量消费 channel-gateway 的群成员档案，按 `channel:group_id:user_id` 隔离。
pub fn upsert_gateway_profiles(
  profiles : Map[String, MemberProfile],
  archive : Array[Json],
  now_ms~ : Double = 0.0,
) -> Unit {
  for row in archive {
    let channel = @sidecar.json_string(row, "channel")
    let group_id = @sidecar.json_string(row, "group_id")
    let raw_id = @sidecar.json_string(row, "platform_user_id")
    let user_id = if raw_id != "" {
      raw_id
    } else {
      @sidecar.json_string(row, "user_id")
    }
    if user_id != "" {
      let key = group_key(channel, group_id, user_id)
      match profiles.get(key) {
        Some(existing) => existing.merge_gateway(row)
        None =>
          match MemberProfile::from_gateway_json(row, now_ms~) {
            Some(profile) => profiles[key] = profile
            None => ()
          }
      }
    }
  }
}

///|
/// 从记忆里的画像 JSON 恢复（用于按群桶持久化后读回）。
pub fn MemberProfile::from_json(value : Json) -> MemberProfile? {
  let user_id = @sidecar.json_string(value, "user_id")
  guard user_id != "" else { return None }
  let profile = MemberProfile::new(
    user_id,
    nickname=@sidecar.json_string(value, "nickname"),
    channel=@sidecar.json_string(value, "channel"),
    group_id=@sidecar.json_string(value, "group_id"),
  )
  profile.messages = @sidecar.json_int(value, "messages")
  profile.last_seen_ms = @sidecar.json_double(value, "last_seen_ms")
  profile.first_seen_ms = @sidecar.json_double(value, "first_seen_ms")
  Some(profile)
}

///|
/// 全部画像的 JSON 形态（按隔离键索引）。
pub fn profiles_to_json(profiles : Map[String, MemberProfile]) -> Json {
  let map : Map[String, Json] = Map([])
  for key, profile in profiles {
    map[key] = profile.to_json()
  }
  Json::object(map)
}
