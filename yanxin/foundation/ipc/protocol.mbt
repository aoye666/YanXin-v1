///|
/// JSON-RPC 2.0 消息（newline-delimited）。
pub(all) enum Message {
  Request(id~ : Int32, method_name~ : String, params~ : Json)
  Response(id~ : Int32, result~ : Json, error~ : String)
  Event(event~ : String, data~ : Json)
}

///|
/// 单条消息上限：8MB（spec 决定）。
pub const MAX_MESSAGE_BYTES : Int32 = 8_388_608

///|
/// 每个连接待处理请求的队列上限（spec Decisions 5：单条 8MB、队列 1000 条）。
pub const MAX_QUEUE_LENGTH : Int32 = 1000

///|
/// 取消请求的方法名：`params = {"id": <目标请求 id>}`。
pub const CANCEL_METHOD : String = "cancel"

///|
/// 消息大小检查：超过上限时返回 false（调用方据此拒绝）。
pub fn within_limit(line : StringView) -> Bool {
  line.length() <= MAX_MESSAGE_BYTES
}

///|
fn object_or_empty(value : Json) -> Map[String, Json] {
  match value {
    Object(map) => map
    _ => Map([])
  }
}

///|
pub fn encode_request(
  id : Int32,
  method_name : String,
  params : Json,
) -> String {
  Json::object({
    "jsonrpc": Json::string("2.0"),
    "id": Json::number(id.to_double()),
    "method": Json::string(method_name),
    "params": params,
  }).stringify()
}

///|
pub fn encode_response(
  id : Int32,
  result : Json,
  error~ : String = "",
) -> String {
  let fields : Map[String, Json] = Map([
    ("jsonrpc", Json::string("2.0")),
    ("id", Json::number(id.to_double())),
  ])
  if error == "" {
    fields["result"] = result
  } else {
    fields["error"] = Json::object({
      "code": Json::number(-32000.0),
      "message": Json::string(error),
    })
  }
  Json::object(fields).stringify()
}

///|
pub fn encode_event(event : String, data : Json) -> String {
  Json::object({
    "jsonrpc": Json::string("2.0"),
    "event": Json::string(event),
    "data": data,
  }).stringify()
}

///|
pub fn decode(line : StringView) -> Message? {
  let json = @json.parse(line) catch { _ => return None }
  let fields = object_or_empty(json)
  match fields.get("method") {
    Some(String(method_name)) => {
      let id = match fields.get("id") {
        Some(Number(value, ..)) => value.to_int()
        _ => 0
      }
      let params = match fields.get("params") {
        Some(value) => value
        None => Json::null()
      }
      Some(Message::Request(id~, method_name~, params~))
    }
    _ =>
      match fields.get("event") {
        Some(String(event)) => {
          let data = match fields.get("data") {
            Some(value) => value
            None => Json::null()
          }
          Some(Message::Event(event~, data~))
        }
        _ => {
          let id = match fields.get("id") {
            Some(Number(value, ..)) => value.to_int()
            _ => 0
          }
          let result = match fields.get("result") {
            Some(value) => value
            None => Json::null()
          }
          let error = match fields.get("error") {
            Some(Object(map)) =>
              match map.get("message") {
                Some(String(message)) => message
                _ => "rpc error"
              }
            _ => ""
          }
          Some(Message::Response(id~, result~, error~))
        }
      }
  }
}
