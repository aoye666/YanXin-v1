///|
/// 世界事件 → 记忆写入参数（visibility = world，Agent 私聊可召回）。
pub fn event_to_memory(event : Json) -> Json {
  let kind = match event {
    Object(map) =>
      match map.get("type") {
        Some(String(text)) => text
        _ => "event"
      }
    _ => "event"
  }
  let content = match event {
    Object(map) =>
      match map.get("content") {
        Some(String(text)) => text
        _ => event.stringify()
      }
    _ => event.stringify()
  }
  Json::object({
    "kind": Json::string(if kind == "say" { "event" } else { "event" }),
    "content": Json::string(content),
    "visibility": Json::string("world"),
    "source": Json::string("world-plugin"),
  })
}

///|
/// 世界页数据：地点、实体、最近事件。
pub fn page_data(state : WorldState) -> Json {
  let places : Array[Json] = []
  for place in state.places() {
    places.push(place.to_json())
  }
  let entities : Array[Json] = []
  for entity in state.entities() {
    entities.push(entity.to_json())
  }
  let events : Array[Json] = []
  let all = state.events()
  let start = if all.length() > 20 { all.length() - 20 } else { 0 }
  for i = start; i < all.length(); i = i + 1 {
    events.push(all[i])
  }
  Json::object({
    "tick": Json::number(state.tick.to_double()),
    "places": Json::array(places),
    "entities": Json::array(entities),
    "events": Json::array(events),
  })
}
