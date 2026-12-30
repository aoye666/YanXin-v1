///|
/// QQ 官方机器人 WebSocket 协议的纯数据面（网关地址、握手/心跳载荷、帧字段）。
///
/// 网络 I/O 在 web-console 的 channel runtime；这里只做可用单测验证的 JSON 变换。
/// 取值参考旧研心 `moon/qqbot/qqbot.mbt`（已在生产验证过的实现）。

///|
/// QQ 官方机器人事件订阅 intents：GROUP_AND_C2C_EVENT (1 << 25)。
pub const QQ_OFFICIAL_INTENTS : Int32 = 33554432

///|
/// 获取网关地址的 HTTP 端点（environment: production / sandbox）。
///
/// `YANXIN_QQ_GATEWAY_URL` 可覆盖：测试指假网关、或者临时切到别的域名。
pub fn qqofficial_gateway_url(environment : String) -> String {
  match @env.get_env_var("YANXIN_QQ_GATEWAY_URL") {
    Some(value) if value != "" => return value
    _ => ()
  }
  if environment == "sandbox" {
    "https://sandbox.api.sgroup.qq.com/gateway"
  } else {
    "https://api.sgroup.qq.com/gateway"
  }
}

///|
/// 取 access token 的 URL（`YANXIN_QQ_TOKEN_URL` 可覆盖）。
pub fn qqofficial_token_url() -> String {
  match @env.get_env_var("YANXIN_QQ_TOKEN_URL") {
    Some(value) if value != "" => return value
    _ => ()
  }
  "https://bots.qq.com/app/getAppAccessToken"
}

///|
/// QQ 官方 REST API 根地址（`YANXIN_QQ_API_BASE` 可覆盖）。
pub fn qqofficial_api_base(environment : String) -> String {
  match @env.get_env_var("YANXIN_QQ_API_BASE") {
    Some(value) if value != "" => return value
    _ => ()
  }
  if environment == "sandbox" {
    "https://sandbox.api.sgroup.qq.com"
  } else {
    "https://api.sgroup.qq.com"
  }
}

///|
/// `op 2` 鉴权载荷。`token` 由调用方拼成 `QQBot <access_token>`。
pub fn qqofficial_identify_payload(token : String, intents : Int32) -> String {
  Json::object({
    "op": Json::number(2.0),
    "d": Json::object({
      "token": Json::string(token),
      "intents": Json::number(intents.to_double()),
      "shard": Json::array([Json::number(0.0), Json::number(1.0)]),
      "properties": Json::object({
        "os": Json::string("linux"),
        "browser": Json::string("yanxin"),
        "device": Json::string("yanxin"),
      }),
    }),
  }).stringify()
}

///|
/// `op 1` 心跳载荷；`seq` 缺失时 `d` 为 null（QQ 允许首拍不带 seq）。
pub fn qqofficial_heartbeat_payload(seq : Int32?) -> String {
  let d : Json = match seq {
    Some(n) => Json::number(n.to_double())
    None => Json::null()
  }
  Json::object({ "op": Json::number(1.0), "d": d }).stringify()
}

///|
/// `op 6` 断线续连载荷（C10）：带上 READY 时的 session_id 与最后收到的 seq，
/// 让网关补发离线期间的消息，而不是重新 identify 丢消息。
pub fn qqofficial_resume_payload(
  token : String,
  session_id : String,
  seq : Int32,
) -> String {
  Json::object({
    "op": Json::number(6.0),
    "d": Json::object({
      "token": Json::string(token),
      "session_id": Json::string(session_id),
      "seq": Json::number(seq.to_double()),
    }),
  }).stringify()
}

///|
/// 解析 Hello（`op 10`）里的心跳间隔（毫秒）；不认识返回 None。
pub fn qqofficial_parse_hello(payload : String) -> Int32? {
  let value = @json.parse(payload) catch { _ => return None }
  let d = match value {
    Object(map) =>
      match map.get("d") {
        Some(v) => v
        None => return None
      }
    _ => return None
  }
  match d {
    Object(map) =>
      match map.get("heartbeat_interval") {
        Some(Number(value, ..)) => Some(value.to_int())
        _ => None
      }
    _ => None
  }
}

///|
/// 取一帧顶层的 `op`（不是 JSON 或没有 op 时给 -1）。
pub fn qqofficial_frame_op(payload : String) -> Int32 {
  let value = @json.parse(payload) catch { _ => return -1 }
  match value {
    Object(map) =>
      match map.get("op") {
        Some(Number(v, ..)) => v.to_int()
        _ => -1
      }
    _ => -1
  }
}

///|
/// 取一帧顶层的 `s`（序号）；没有给 None。
pub fn qqofficial_frame_seq(payload : String) -> Int32? {
  let value = @json.parse(payload) catch { _ => return None }
  match value {
    Object(map) =>
      match map.get("s") {
        Some(Number(v, ..)) => Some(v.to_int())
        _ => None
      }
    _ => None
  }
}

///|
/// 取 dispatch 的 `t` 字段（C2C_MESSAGE_CREATE / READY …）。
pub fn qqofficial_dispatch_kind(payload : String) -> String {
  let value = @json.parse(payload) catch { _ => return "" }
  match value {
    Object(map) =>
      match map.get("t") {
        Some(String(s)) => s
        _ => ""
      }
    _ => ""
  }
}

///|
/// `READY` 帧的 `d.session_id`；没有给 ""。
pub fn qqofficial_ready_session(payload : String) -> String {
  let value = @json.parse(payload) catch { _ => return "" }
  match value {
    Object(map) =>
      match map.get("d") {
        Some(Object(d)) =>
          match d.get("session_id") {
            Some(String(s)) => s
            _ => ""
          }
        _ => ""
      }
    _ => ""
  }
}

///|
/// 发一条被动回复的 JSON 体（QQ 官方 v2 用户消息 API）。
pub fn qqofficial_reply_body(
  content : String,
  msg_id : String,
  msg_seq : Int32,
) -> String {
  Json::object({
    "content": Json::string(content),
    "msg_type": Json::number(0.0),
    "msg_id": Json::string(msg_id),
    "msg_seq": Json::number(msg_seq.to_double()),
  }).stringify()
}
