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
