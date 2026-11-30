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
