///|
/// 表情包条目。
pub struct Sticker {
  name : String
  keywords : Array[String]
  uri : String
}

///|
pub fn Sticker::new(
  name : String,
  keywords~ : Array[String] = [],
  uri~ : String = "",
) -> Sticker {
  { name, keywords, uri, }
}

///|
/// 内置表情包（第一版只给少量占位）。
pub fn builtin_stickers() -> Array[Sticker] {
  [
    Sticker::new(
      "开心",
      keywords=["开心", "哈哈", "好耶"],
      uri="stickers/happy.png",
    ),
    Sticker::new(
      "委屈",
      keywords=["委屈", "难过", "呜"],
      uri="stickers/sad.png",
    ),
    Sticker::new(
      "晚安",
      keywords=["晚安", "睡了"],
      uri="stickers/goodnight.png",
    ),
  ]
}

///|
/// 按文本关键词挑一个表情包。
pub fn pick_sticker(text : String, stickers : Array[Sticker]) -> Sticker? {
  for sticker in stickers {
    for keyword in sticker.keywords {
      if keyword != "" && text.contains(keyword) {
        return Some(sticker)
      }
    }
  }
  None
}
