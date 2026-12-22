// ── Milky SDK 事件接收（MoonBit）──────────────────────────────────────
//
// 对齐 `milky-python-sdk` 的 `events_sse()` / `events_ws()`：
//   · SSE：GET {base}/event，逐行解析 `data:` 事件块；
//   · WebSocket：{ws}/event?access_token=…，逐条 JSON 事件；
//   · access_token 走 Bearer（HTTP）或 query（WebSocket）。

///|
/// 事件回调：成功解析出一个事件 JSON 后调用。
pub type RawEventHandler = async (Json) -> Unit

///|
/// http(s):// → ws(s)://，并拼 `/event`。
pub fn event_ws_url(base_url : String, access_token : String) -> String {
  let base = match base_url.has_prefix("https://") {
    true => "wss://" + base_url[8:].to_owned()
    false =>
      match base_url.has_prefix("http://") {
        true => "ws://" + base_url[7:].to_owned()
        false => base_url
      }
  }
  let query = if access_token != "" {
    "?access_token=" + access_token
  } else {
    ""
  }
  let base_clean = strip_trailing_slash_public(base)
  base_clean + "/event" + query
}

///|
fn strip_trailing_slash_public(value : String) -> String {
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
/// 通过 SSE 持续接收事件；连接失败 / HTTP 非 200 抛 MilkyError。
pub async fn MilkyClient::events_sse(
  self : MilkyClient,
  on_event : RawEventHandler,
) -> Unit raise MilkyError {
  let url = self.base_url + "/event"
  let headers : Map[@http.CaseInsensitiveString, String] = Map([])
  if self.access_token != "" {
    headers[@http.CaseInsensitiveString("authorization")] = "Bearer " +
      self.access_token
  }
  let (response, reader) = @http.get_stream(url, headers~) catch {
    error => raise http_error(0, "SSE 连接失败：\{error}")
  }
  if response.code != 200 {
    raise http_error(response.code, "SSE 连接失败")
  }
  let mut data = ""
  for ;; {
    let line = reader.read_until("\n") catch { _ => break }
    match line {
      None => break
      Some(raw) => {
        let text = raw.trim()
        if text == "" {
          if data != "" {
            let payload = @json.parse(data) catch { _ => Json::null() }
            if payload is Object(_) {
              on_event(payload) catch {
                _ => ()
              }
            }
            data = ""
          }
        } else if text.has_prefix("data:") {
          let piece : String = text[5:].to_owned().trim().to_owned()
          data = if data == "" { piece } else { data + piece }
        }
      }
    }
  }
}

///|
/// 通过 WebSocket 持续接收事件；连接失败抛 MilkyError。
pub async fn MilkyClient::events_ws(
  self : MilkyClient,
  on_event : RawEventHandler,
) -> Unit raise MilkyError {
  let url = event_ws_url(self.base_url, self.access_token)
  let ws = @websocket.connect(url) catch {
    error => raise http_error(0, "WebSocket 连接失败：\{error}")
  }
  defer ws.close()
  for ;; {
    let message = ws.recv() catch { _ => break }
    let text = message.read_all().text() catch { _ => continue }
    if text == "" {
      continue
    }
    let payload = @json.parse(text) catch { _ => continue }
    if payload is Object(_) {
      on_event(payload) catch {
        _ => ()
      }
    }
  }
}
