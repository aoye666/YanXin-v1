///|
/// 能力支持级别。
pub(all) enum SupportLevel {
  Supported
  Partial
  Unsupported
}

///|
pub fn SupportLevel::to_string(self : SupportLevel) -> String {
  match self {
    Supported => "supported"
    Partial => "partial"
    Unsupported => "unsupported"
  }
}

///|
pub fn SupportLevel::from_string(value : String) -> SupportLevel {
  match value {
    "supported" => Supported
    "partial" => Partial
    _ => Unsupported
  }
}

///|
/// 能力合并规则（C9）：只有两边都 Supported 才是 Supported；
/// 两边都 Unsupported 才是 Unsupported；其余（含 Partial 与 supported+unsupported）都是 Partial。
pub fn SupportLevel::merge(a : SupportLevel, b : SupportLevel) -> SupportLevel {
  match (a, b) {
    (Supported, Supported) => Supported
    (Unsupported, Unsupported) => Unsupported
    _ => Partial
  }
}

///|
/// 渠道能力矩阵。
pub struct CapabilityMatrix {
  text : SupportLevel
  image : SupportLevel
  voice : SupportLevel
  video : SupportLevel
  file : SupportLevel
  quote : SupportLevel
  at : SupportLevel
  face : SupportLevel
  recall : SupportLevel
  group_admin : SupportLevel
}

///|
pub fn CapabilityMatrix::new(
  text~ : SupportLevel = Unsupported,
  image~ : SupportLevel = Unsupported,
  voice~ : SupportLevel = Unsupported,
  video~ : SupportLevel = Unsupported,
  file~ : SupportLevel = Unsupported,
  quote~ : SupportLevel = Unsupported,
  at~ : SupportLevel = Unsupported,
  face~ : SupportLevel = Unsupported,
  recall~ : SupportLevel = Unsupported,
  group_admin~ : SupportLevel = Unsupported,
) -> CapabilityMatrix {
  { text, image, voice, video, file, quote, at, face, recall, group_admin, }
}

///|
/// Milky：主渠道，能力最全。
pub fn CapabilityMatrix::milky() -> CapabilityMatrix {
  CapabilityMatrix::new(
    text=Supported,
    image=Supported,
    voice=Supported,
    video=Supported,
    file=Supported,
    quote=Supported,
    at=Supported,
    face=Supported,
    recall=Supported,
    group_admin=Supported,
  )
}

///|
/// QQ 官方：私聊 C2C + 群 @，富媒体支持有限。
pub fn CapabilityMatrix::qq_official() -> CapabilityMatrix {
  CapabilityMatrix::new(
    text=Supported,
    image=Supported,
    voice=Partial,
    video=Partial,
    file=Supported,
    quote=Partial,
    at=Supported,
    face=Supported,
    recall=Partial,
    group_admin=Unsupported,
  )
}

///|
/// OneBot 11 兼容档：只保证迁移所需基础消息与群管。
pub fn CapabilityMatrix::onebot11() -> CapabilityMatrix {
  CapabilityMatrix::new(
    text=Supported,
    image=Supported,
    voice=Partial,
    video=Partial,
    file=Supported,
    quote=Supported,
    at=Supported,
    face=Supported,
    recall=Supported,
    group_admin=Supported,
  )
}

///|
pub fn CapabilityMatrix::for_channel(channel : String) -> CapabilityMatrix {
  match channel {
    "milky" => CapabilityMatrix::milky()
    "qq-official" => CapabilityMatrix::qq_official()
    "onebot11" => CapabilityMatrix::onebot11()
    _ => CapabilityMatrix::new()
  }
}

///|
pub fn CapabilityMatrix::level_of(
  self : CapabilityMatrix,
  kind : String,
) -> SupportLevel {
  match kind {
    "text" => self.text
    "image" => self.image
    "voice" => self.voice
    "video" => self.video
    "file" => self.file
    "quote" => self.quote
    "at" => self.at
    "face" => self.face
    "recall" => self.recall
    "group_admin" => self.group_admin
    _ => Unsupported
  }
}

///|
pub fn CapabilityMatrix::to_json(self : CapabilityMatrix) -> Json {
  Json::object({
    "text": Json::string(self.text.to_string()),
    "image": Json::string(self.image.to_string()),
    "voice": Json::string(self.voice.to_string()),
    "video": Json::string(self.video.to_string()),
    "file": Json::string(self.file.to_string()),
    "quote": Json::string(self.quote.to_string()),
    "at": Json::string(self.at.to_string()),
    "face": Json::string(self.face.to_string()),
    "recall": Json::string(self.recall.to_string()),
    "group_admin": Json::string(self.group_admin.to_string()),
  })
}

///|
/// 从落库的 JSON 读回能力矩阵（C7）；缺字段按 Unsupported 处理。
pub fn CapabilityMatrix::from_json(value : Json) -> CapabilityMatrix {
  let level = fn(key : String) -> SupportLevel {
    match value {
      Object(map) =>
        match map.get(key) {
          Some(String(text)) => SupportLevel::from_string(text)
          _ => Unsupported
        }
      _ => Unsupported
    }
  }
  CapabilityMatrix::new(
    text=level("text"),
    image=level("image"),
    voice=level("voice"),
    video=level("video"),
    file=level("file"),
    quote=level("quote"),
    at=level("at"),
    face=level("face"),
    recall=level("recall"),
    group_admin=level("group_admin"),
  )
}

///|
/// 合并两份能力矩阵（C9）：逐项按 `SupportLevel::merge` 计算。
pub fn CapabilityMatrix::merge(
  self : CapabilityMatrix,
  other : CapabilityMatrix,
) -> CapabilityMatrix {
  CapabilityMatrix::new(
    text=SupportLevel::merge(self.text, other.text),
    image=SupportLevel::merge(self.image, other.image),
    voice=SupportLevel::merge(self.voice, other.voice),
    video=SupportLevel::merge(self.video, other.video),
    file=SupportLevel::merge(self.file, other.file),
    quote=SupportLevel::merge(self.quote, other.quote),
    at=SupportLevel::merge(self.at, other.at),
    face=SupportLevel::merge(self.face, other.face),
    recall=SupportLevel::merge(self.recall, other.recall),
    group_admin=SupportLevel::merge(self.group_admin, other.group_admin),
  )
}

///|
/// 一组消息段的整体支持级别（C9）：逐段合并，空段落按 Unsupported。
pub fn CapabilityMatrix::support_for_segments(
  self : CapabilityMatrix,
  segments : Array[MessageSegment],
) -> SupportLevel {
  if segments.length() == 0 {
    return Unsupported
  }
  // 合并的单位元是 `Supported`（两边都 Supported 才是 Supported），
  // 从 Unsupported 起步会让任意 Supported 段先被压成 Partial，语义反了。
  let mut level = Supported
  for segment in segments {
    level = SupportLevel::merge(level, self.level_of(segment.kind()))
  }
  level
}

///|
/// 一个 BotAction 的整体支持级别（C9）：用于下行前的能力判定，禁止静默降级。
pub fn CapabilityMatrix::support_for_action(
  self : CapabilityMatrix,
  action : BotAction,
) -> SupportLevel {
  match action {
    SendMessage(send) => self.support_for_segments(send.segments)
    Recall(_) => self.level_of("recall")
    GroupAdmin(_) => self.level_of("group_admin")
  }
}

///|
/// 能力摘要：逐项列出「支持 / 部分支持 / 不支持」的数量，供 WebUI 展示。
pub fn CapabilityMatrix::summary(self : CapabilityMatrix) -> Json {
  let levels = [
    self.text,
    self.image,
    self.voice,
    self.video,
    self.file,
    self.quote,
    self.at,
    self.face,
    self.recall,
    self.group_admin,
  ]
  let mut supported = 0
  let mut partial = 0
  let mut unsupported = 0
  for level in levels {
    match level {
      Supported => supported = supported + 1
      Partial => partial = partial + 1
      Unsupported => unsupported = unsupported + 1
    }
  }
  Json::object({
    "supported": Json::number(supported.to_double()),
    "partial": Json::number(partial.to_double()),
    "unsupported": Json::number(unsupported.to_double()),
  })
}
