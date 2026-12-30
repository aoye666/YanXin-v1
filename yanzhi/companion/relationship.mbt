///|
/// 关系记忆：称呼、偏好、重要日期。
pub struct Relationship {
  nickname : String
  preferences : Array[String]
  important_dates : Array[String]
}

///|
pub fn Relationship::new(
  nickname~ : String = "",
  preferences~ : Array[String] = [],
  important_dates~ : Array[String] = [],
) -> Relationship {
  { nickname, preferences, important_dates, }
}

///|
pub fn Relationship::to_json(self : Relationship) -> Json {
  let preferences : Array[Json] = []
  for item in self.preferences {
    preferences.push(Json::string(item))
  }
  let dates : Array[Json] = []
  for item in self.important_dates {
    dates.push(Json::string(item))
  }
  Json::object({
    "nickname": Json::string(self.nickname),
    "preferences": Json::array(preferences),
    "important_dates": Json::array(dates),
  })
}

///|
/// 合并两份关系记忆（去重，昵称非空优先）。
pub fn merge(a : Relationship, b : Relationship) -> Relationship {
  let nickname = if a.nickname != "" { a.nickname } else { b.nickname }
  let preferences : Array[String] = []
  for item in a.preferences {
    preferences.push(item)
  }
  for item in b.preferences {
    if !preferences.contains(item) {
      preferences.push(item)
    }
  }
  let dates : Array[String] = []
  for item in a.important_dates {
    dates.push(item)
  }
  for item in b.important_dates {
    if !dates.contains(item) {
      dates.push(item)
    }
  }
  { nickname, preferences, important_dates: dates, }
}

///|
/// 从记忆 JSON 恢复关系（与 `to_json` 对称）。
pub fn Relationship::from_json(value : Json) -> Relationship {
  Relationship::new(
    nickname=@sidecar.json_string(value, "nickname"),
    preferences=@sidecar.json_string_array(value, "preferences"),
    important_dates=@sidecar.json_string_array(value, "important_dates"),
  )
}

///|
/// 取标记词之后的一小段文本，遇到常见标点 / 语气词截断。
fn take_after(text : String, marker : String) -> String {
  match text.find(marker) {
    Some(index) => {
      let rest = text[index + marker.length():].to_owned()
      let stops = [
        "，", "。", "！", "？", "、", ",", ".", "!", "?", "；", ";", "\n", " ",
        "的", "吧", "呀", "哦", "呢", "。",
      ]
      let mut end = rest.length()
      for mark in stops {
        match rest.find(mark) {
          Some(at) => if at < end {
            end = at
          }
          None => ()
        }
      }
      rest[:end].trim().to_owned()
    }
    None => ""
  }
}

///|
/// 取字符串末尾 1–2 位数字，并限制在 `[min, max]` 范围内（用于月 / 日）。
fn trailing_number(text : String, min : Int32, max : Int32) -> String {
  let tail = text.trim().to_owned()
  if tail.length() >= 2 {
    let two = tail[tail.length() - 2:].to_owned()
    let parsed = @string.parse_int(two) catch { _ => -1 }
    if parsed >= min && parsed <= max {
      return two
    }
  }
  if tail.length() >= 1 {
    let one = tail[tail.length() - 1:].to_owned()
    let parsed = @string.parse_int(one) catch { _ => -1 }
    if parsed >= min && parsed <= max {
      return one
    }
  }
  ""
}

///|
/// 提取 `M月D日` 形式的日期（含 `YYYY年M月D日`）。
fn extract_cn_dates(text : String) -> Array[String] {
  let found : Array[String] = []
  let mut rest = text
  for i = 0; i < 20; i = i + 1 {
    match rest.find("月") {
      Some(month_at) => {
        let before = rest[:month_at].to_owned()
        let month = trailing_number(before, 1, 12)
        let after_month = rest[month_at + 1:].to_owned()
        match after_month.find("日") {
          Some(day_at) => {
            let day_text = after_month[:day_at].to_owned()
            let day = trailing_number(day_text, 1, 31)
            if month != "" && day != "" {
              let label = month + "月" + day + "日"
              if !found.contains(label) {
                found.push(label)
              }
            }
            rest = after_month[day_at + 1:].to_owned()
          }
          None => break
        }
      }
      None => break
    }
  }
  found
}

///|
/// 提取 `YYYY-MM-DD` 形式的日期。
fn extract_iso_dates(text : String) -> Array[String] {
  let found : Array[String] = []
  let parts = text.split("-").collect()
  for i = 0; i + 2 < parts.length(); i = i + 1 {
    let year_part = parts[i].trim().to_owned()
    let month_part = parts[i + 1].trim().to_owned()
    let day_part = parts[i + 2].trim().to_owned()
    if year_part.length() >= 4 &&
      month_part.length() >= 2 &&
      day_part.length() >= 2 {
      let year = year_part[year_part.length() - 4:].to_owned()
      let month = month_part[:2].to_owned()
      let day = day_part[:2].to_owned()
      let yy = @string.parse_int(year) catch { _ => -1 }
      let mm = @string.parse_int(month) catch { _ => -1 }
      let dd = @string.parse_int(day) catch { _ => -1 }
      if yy >= 1900 && yy <= 2100 && mm >= 1 && mm <= 12 && dd >= 1 && dd <= 31 {
        let label = year + "-" + month + "-" + day
        if !found.contains(label) {
          found.push(label)
        }
      }
    }
  }
  found
}

///|
/// 从一段对话 / 记忆文本里提取关系记忆（称呼、偏好、重要日期）。
///
/// 规则化提取，不做人格编造：没匹配到就留空，由 `merge` 与已有关系合并。
pub fn extract_relationship(text : String) -> Relationship {
  let mut nickname = ""
  for marker in ["你可以叫我", "称呼我", "叫我"] {
    if nickname == "" {
      let candidate = take_after(text, marker)
      if candidate.length() > 0 && candidate.length() <= 20 {
        nickname = candidate
      }
    }
  }
  let preferences : Array[String] = []
  for marker in ["喜欢", "偏好", "爱吃", "爱喝"] {
    let candidate = take_after(text, marker)
    if candidate != "" && !text.contains("不" + marker) {
      for part in candidate.split("和").collect() {
        for item in part.split("、").collect() {
          let pref = item.trim().to_owned()
          if pref.length() > 0 &&
            pref.length() <= 20 &&
            !preferences.contains(pref) {
            preferences.push(pref)
          }
        }
      }
    }
  }
  let dates : Array[String] = []
  for date in extract_cn_dates(text) {
    let label = if text.contains("生日") {
      "生日 " + date
    } else if text.contains("纪念日") {
      "纪念日 " + date
    } else {
      date
    }
    if !dates.contains(label) {
      dates.push(label)
    }
  }
  for date in extract_iso_dates(text) {
    if !dates.contains(date) {
      dates.push(date)
    }
  }
  Relationship::new(
    nickname~,
    preferences~,
    important_dates=dates,
  )
}

///|
/// 从多条消息里累积提取并合并关系记忆。
pub fn extract_from_messages(messages : Array[String]) -> Relationship {
  let mut result = Relationship::new()
  for message in messages {
    result = merge(result, extract_relationship(message))
  }
  result
}

///|
/// 关系记忆写进 Agent 级记忆桶（与日记同档，私聊可召回）。
pub async fn save_relationship(
  host : &@sidecar.Host,
  relationship : Relationship,
) -> Bool noraise {
  let _ = host.memory_write(
    "agent",
    "",
    "relationship",
    relationship.to_json().stringify(),
    "companion-plugin",
    "private",
  ) catch {
    _ => return false
  }
  true
}
