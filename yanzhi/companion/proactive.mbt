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

///|
/// 转成 `host/message.send` 的提交通道参数（五个契约字段）。
/// `quiet_hours` 只作插件侧建议，免打扰 / 频率 / 配额一律由核心治理（Q97）。
pub fn ProactiveRequest::to_host_params(
  self : ProactiveRequest,
  channel : String,
  target : String,
  content : String,
) -> Json {
  Json::object({
    "channel": Json::string(channel),
    "target": Json::string(target),
    "content": Json::string(content),
    "reason": Json::string(self.reason),
    "urgency": Json::string(self.urgency.to_string()),
  })
}

///|
/// 通过 `message.send` 权限向核心提交主动消息请求。
///
/// 返回核心的裁决 JSON（`ok` / `denied` / `id`）；核心拒绝不算插件失败，
/// 调用方据此决定是否稍后重试。没拿到 `message.send` 权限时抛 `SidecarError`。
pub async fn submit_proactive(
  host : &@sidecar.Host,
  channel : String,
  target : String,
  content : String,
  request : ProactiveRequest,
) -> Result[Json, String] noraise {
  guard channel != "" else { return Err("主动消息缺少 channel") }
  guard target != "" else { return Err("主动消息缺少 target") }
  guard content != "" else { return Err("主动消息缺少 content") }
  let response = host.message_send(
    channel,
    target,
    content,
    request.reason,
    request.urgency,
  ) catch {
    @sidecar.SidecarError::SidecarError(message~) => return Err(message)
  }
  Ok(response)
}

///|
/// 核心是否受理了这次主动消息请求。
pub fn proactive_approved(response : Json) -> Bool {
  match response {
    Object(map) =>
      match map.get("ok") {
        Some(True) => true
        _ => false
      }
    _ => false
  }
}
