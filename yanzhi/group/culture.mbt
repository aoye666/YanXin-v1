///|
/// 群文化：记录梗 / 黑话 / 常用表情的出现次数，并按群记忆桶持久化。
///
/// 表情来源包括 QQ/Milky 的 `[表情名]` / `[face:xx]` 标记、`:code:` 短码，
/// 以及常见 Unicode emoji；短语与表情分开统计，避免表情把梗榜挤掉。
pub struct GroupCulture {
  phrases : Map[String, Int32]
  emojis : Map[String, Int32]
}

///|
pub fn GroupCulture::new() -> GroupCulture {
  { phrases: Map([]), emojis: Map([]), }
}

///|
pub fn GroupCulture::learn(self : GroupCulture, phrase : String) -> Unit {
  guard phrase != "" else { return }
  let count = match self.phrases.get(phrase) {
    Some(value) => value + 1
    None => 1
  }
  self.phrases[phrase] = count
}

///|
pub fn GroupCulture::count_of(self : GroupCulture, phrase : String) -> Int32 {
  match self.phrases.get(phrase) {
    Some(value) => value
    None => 0
  }
}

///|
/// 记一次表情出现。
pub fn GroupCulture::learn_emoji(self : GroupCulture, emoji : String) -> Unit {
  guard emoji != "" else { return }
  let count = match self.emojis.get(emoji) {
    Some(value) => value + 1
    None => 1
  }
  self.emojis[emoji] = count
}

///|
pub fn GroupCulture::count_of_emoji(
  self : GroupCulture,
  emoji : String,
) -> Int32 {
  match self.emojis.get(emoji) {
    Some(value) => value
    None => 0
  }
}

///|
/// 从消息文本里提取表情标记与常见 Unicode emoji（去重）。
pub fn extract_emojis(text : String) -> Array[String] {
  let found : Array[String] = []
  let push_unique = fn(item : String) {
    if item != "" && !found.contains(item) {
      found.push(item)
    }
  }
  // `[开心]` / `[face:178]` 一类本地表情与 QQ 表情标记
  let brackets = text.split("[").collect()
  for i = 1; i < brackets.length(); i = i + 1 {
    let close = brackets[i].split("]").collect()
    if close.length() > 0 {
      let inner = close[0].to_owned()
      if inner.length() > 0 &&
        inner.length() <= 24 &&
        !inner.contains(" ") &&
        !inner.contains("\n") {
        push_unique("[" + inner + "]")
      }
    }
  }
  // `:smile:` 一类短码
  let codes = text.split(":").collect()
  for i = 1; i + 1 < codes.length(); i = i + 2 {
    let code = codes[i].to_owned()
    if code.length() > 0 &&
      code.length() <= 20 &&
      !code.contains(" ") &&
      !code.contains("\n") &&
      !code.contains(".") {
      push_unique(":" + code + ":")
    }
  }
  // 常见 Unicode emoji
  for emoji in [
    "😂", "😊", "😭", "😅", "🥰", "🤔", "👍", "👏", "🎉", "✨", "❤️", "🌸",
  ] {
    if text.contains(emoji) {
      push_unique(emoji)
    }
  }
  found
}

///|
/// 去掉词两端的标点（只清理常见中英文标点，不改动词内部）。
fn trim_punctuation(token : String) -> String {
  let marks = [
    " ", "\n", "\t", "\r", "，", "。", "！", "？", "、", ",", ".", "!", "?",
    "；", ";", "：", ":", "\"", "'", "（", "）", "(", ")", "【", "】", "[",
    "]", "~", "～", "-", "—", "_",
  ]
  let mut value = token
  for i = 0; i < 8; i = i + 1 {
    let mut changed = false
    for mark in marks {
      if !changed && value.has_prefix(mark) {
        value = value[mark.length():].to_owned()
        changed = true
      }
    }
    if !changed {
      break
    }
  }
  for i = 0; i < 8; i = i + 1 {
    let mut changed = false
    for mark in marks {
      if !changed && value.has_suffix(mark) {
        value = value[:value.length() - mark.length()].to_owned()
        changed = true
      }
    }
    if !changed {
      break
    }
  }
  value
}

///|
/// 从一条群消息学习梗 / 黑话与表情。
pub fn GroupCulture::learn_message(self : GroupCulture, text : String) -> Unit {
  let emojis = extract_emojis(text)
  for emoji in emojis {
    self.learn_emoji(emoji)
  }
  for raw in text.split(" ").collect() {
    let raw_text = raw.to_owned()
    // 表情标记与短码不进梗榜
    let markup = raw_text.contains("[") ||
      raw_text.contains("]") ||
      (raw_text.has_prefix(":") && raw_text.has_suffix(":"))
    if !markup {
      let mut cleaned = raw_text
      for emoji in emojis {
        cleaned = cleaned.replace_all(old=emoji, new="")
      }
      let token = trim_punctuation(cleaned)
      if token.length() >= 2 && token.length() <= 24 && !token.contains("[") {
        self.learn(token)
      }
    }
  }
}

///|
/// 取最常见的 N 个表情（按次数降序）。
pub fn GroupCulture::top_emojis(
  self : GroupCulture,
  limit~ : Int32 = 10,
) -> Array[(String, Int32)] {
  let entries : Array[(String, Int32)] = []
  for emoji, count in self.emojis {
    entries.push((emoji, count))
  }
  entries.sort_by(fn(a, b) { b.1.compare(a.1) })
  let max = if entries.length() < limit { entries.length() } else { limit }
  let result : Array[(String, Int32)] = []
  for i = 0; i < max; i = i + 1 {
    result.push(entries[i])
  }
  result
}

///|
/// 群文化快照（写进群记忆桶的正文）。
pub fn GroupCulture::to_json(self : GroupCulture) -> Json {
  let phrases : Map[String, Json] = Map([])
  for phrase, count in self.phrases {
    phrases[phrase] = Json::number(count.to_double())
  }
  let emojis : Map[String, Json] = Map([])
  for emoji, count in self.emojis {
    emojis[emoji] = Json::number(count.to_double())
  }
  Json::object({
    "phrases": Json::object(phrases),
    "emojis": Json::object(emojis),
  })
}

///|
/// 从群记忆桶里的快照恢复群文化。
pub fn GroupCulture::from_json(value : Json) -> GroupCulture {
  let culture = GroupCulture::new()
  match @sidecar.json_field(value, "phrases") {
    Object(map) =>
      for phrase, count in map {
        match count {
          Number(number, ..) => {
            let mut times = number.to_int()
            while times > 0 {
              culture.learn(phrase)
              times = times - 1
            }
          }
          _ => ()
        }
      }
    _ => ()
  }
  match @sidecar.json_field(value, "emojis") {
    Object(map) =>
      for emoji, count in map {
        match count {
          Number(number, ..) => {
            let mut times = number.to_int()
            while times > 0 {
              culture.learn_emoji(emoji)
              times = times - 1
            }
          }
          _ => ()
        }
      }
    _ => ()
  }
  culture
}

///|
/// 取最常见的 N 个短语。
pub fn GroupCulture::top_phrases(
  self : GroupCulture,
  limit~ : Int32 = 10,
) -> Array[String] {
  let entries : Array[(String, Int32)] = []
  for phrase, count in self.phrases {
    entries.push((phrase, count))
  }
  entries.sort_by(fn(a, b) { b.1.compare(a.1) })
  let result : Array[String] = []
  let max = if entries.length() < limit { entries.length() } else { limit }
  for i = 0; i < max; i = i + 1 {
    result.push(entries[i].0)
  }
  result
}
