///|
/// 群文化：记录梗 / 黑话 / 常用表情的出现次数。
pub struct GroupCulture {
  phrases : Map[String, Int32]
}

///|
pub fn GroupCulture::new() -> GroupCulture {
  { phrases: Map([]), }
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
