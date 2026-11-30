///|
/// 主动消息请求：插件只请求，频率 / 免打扰 / 配额由核心治理（Q97）。
pub struct ProactiveRequest {
  reason : String
  urgency : Int32
  quiet_hours : Bool
}

///|
pub fn ProactiveRequest::new(
  reason : String,
  urgency~ : Int32 = 50,
  quiet_hours~ : Bool = false,
) -> ProactiveRequest {
  { reason, urgency, quiet_hours, }
}

///|
pub fn ProactiveRequest::to_json(self : ProactiveRequest) -> Json {
  Json::object({
    "reason": Json::string(self.reason),
    "urgency": Json::number(self.urgency.to_double()),
    "quiet_hours": Json::boolean(self.quiet_hours),
  })
}
