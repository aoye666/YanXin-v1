///|
/// 群成员画像（在 channel-gateway 档案之上补充互动统计）。
pub struct MemberProfile {
  user_id : String
  mut nickname : String
  mut messages : Int32
  mut last_seen_ms : Double
}

///|
pub fn MemberProfile::new(
  user_id : String,
  nickname~ : String = "",
) -> MemberProfile {
  { user_id, nickname, messages: 0, last_seen_ms: 0.0, }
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
  })
}
