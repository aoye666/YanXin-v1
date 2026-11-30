///|
/// 语音消息元数据（第一版只做基础收发，不做实时通话）。
pub fn voice_meta(duration_s : Int32, format~ : String = "silk") -> Json {
  Json::object({
    "type": Json::string("voice"),
    "duration_s": Json::number(duration_s.to_double()),
    "format": Json::string(format),
  })
}
