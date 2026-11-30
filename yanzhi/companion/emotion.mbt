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
