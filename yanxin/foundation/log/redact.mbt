///|
/// 敏感字段名（小写匹配）：命中后整值替换为 `***`。
let sensitive_keys : Array[String] = [
  "api_key", "apikey", "api-key", "token", "access_token", "refresh_token", "secret",
  "client_secret", "app_secret", "password", "passwd", "authorization", "cookie",
  "session_key", "private_key",
]

///|
fn is_sensitive_key(key : String) -> Bool {
  let lowered = key.to_lower()
  for name in sensitive_keys {
    if lowered.contains(name) {
      return true
    }
  }
  false
}

///|
let redacted : String = "***"

///|
/// 递归脱敏 JSON：敏感键的值替换为 `***`，数组与对象逐层处理。
pub fn redact_json(value : Json) -> Json {
  match value {
    Object(map) => {
      let out : Map[String, Json] = Map([])
      for key, item in map {
        if is_sensitive_key(key) {
          out[key] = Json::string(redacted)
        } else {
          out[key] = redact_json(item)
        }
      }
      Json::object(out)
    }
    Array(items) => {
      let out : Array[Json] = []
      for item in items {
        out.push(redact_json(item))
      }
      Json::array(out)
    }
    _ => value
  }
}

///|
fn is_credential_terminator(ch : Char) -> Bool {
  ch == ' ' ||
  ch == '"' ||
  ch == ',' ||
  ch == '\n' ||
  ch == ')' ||
  ch == ']' ||
  ch == '\''
}

///|
fn redact_after_prefix(
  text : String,
  prefix : String,
  min_len : Int32,
) -> String {
  let out = StringBuilder()
  let mut rest : String = text
  for ;; {
    match rest.find(prefix) {
      Some(at) => {
        let head = rest[:at].to_owned()
        out.write_string(head)
        out.write_string(prefix)
        let tail = rest[at + prefix.length():].to_owned()
        let mut end = 0
        while end < tail.length() {
          let ch = tail.get_char(end).unwrap_or(' ')
          if is_credential_terminator(ch) {
            break
          }
          end = end + 1
        }
        if end >= min_len {
          out.write_string(redacted)
        } else {
          out.write_string(tail[:end].to_owned())
        }
        rest = tail[end:].to_owned()
      }
      None => {
        out.write_string(rest)
        break
      }
    }
  }
  out.to_string()
}

///|
/// 文本脱敏：把形如 `sk-...`、`Bearer ...` 的凭据替换掉。
/// 用于日志正文；不追求穷尽，只拦最常见的泄漏形态。
pub fn redact_text(text : String) -> String {
  let step1 = redact_after_prefix(text, "sk-", 6)
  redact_after_prefix(step1, "Bearer ", 6)
}
