///|
/// 情绪状态：长期持久化，不随会话重置。
pub struct Emotion {
  mut mood : Int32
  mut energy : Int32
  mut intimacy : Int32
}

///|
pub fn Emotion::new(
  mood~ : Int32 = 60,
  energy~ : Int32 = 70,
  intimacy~ : Int32 = 30,
) -> Emotion {
  { mood, energy, intimacy, }
}

///|
/// 时间衰减：每天精力下降 5；心情向 50 回归；亲密度缓慢下降。
pub fn Emotion::decay(self : Emotion, days : Int32) -> Unit {
  guard days > 0 else { return }
  self.energy = if self.energy - days * 5 < 0 {
    0
  } else {
    self.energy - days * 5
  }
  let mood_delta = if self.mood > 50 {
    -days
  } else if self.mood < 50 {
    days
  } else {
    0
  }
  self.mood = clamp(self.mood + mood_delta)
  self.intimacy = clamp(self.intimacy - days)
}

///|
fn clamp(value : Int32) -> Int32 {
  if value < 0 {
    0
  } else if value > 100 {
    100
  } else {
    value
  }
}

///|
pub fn Emotion::to_json(self : Emotion) -> Json {
  Json::object({
    "mood": Json::number(self.mood.to_double()),
    "energy": Json::number(self.energy.to_double()),
    "intimacy": Json::number(self.intimacy.to_double()),
  })
}

///|
pub fn Emotion::from_json(value : Json) -> Emotion {
  let map = match value {
    Object(map) => map
    _ => Map([])
  }
  let get = fn(key : String, default : Int32) -> Int32 {
    match map.get(key) {
      Some(Number(number, ..)) => number.to_int()
      _ => default
    }
  }
  {
    mood: get("mood", 60),
    energy: get("energy", 70),
    intimacy: get("intimacy", 30),
  }
}

///|
/// 持久化情绪到文件（实际格式为 JSON，扩展名常用 `emotion.yml`）。
pub async fn save_emotion(
  path : String,
  emotion : Emotion,
) -> Result[Unit, String] {
  let bytes = @utf8.encode(emotion.to_json().stringify())
  @fs.write_file(path, bytes) catch {
    _ => return Err("写入情绪文件失败：" + path)
  }
  Ok(())
}

///|
/// 从文件读取情绪；文件缺失 / 非 UTF-8 / 非法 JSON 时返回错误。
pub async fn load_emotion(path : String) -> Result[Emotion, String] {
  let data = @fs.read_file(path) catch {
    _ => return Err("读取情绪文件失败：" + path)
  }
  let text = data.text() catch {
    _ => return Err("情绪文件不是 UTF-8：" + path)
  }
  let json = @json.parse(text) catch {
    _ => return Err("情绪文件不是合法 JSON：" + path)
  }
  Ok(Emotion::from_json(json))
}
