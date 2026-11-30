///|
/// 世界工具返回值：状态。
pub fn status_json(state : WorldState) -> Json {
  Json::object({
    "tick": Json::number(state.tick.to_double()),
    "time_ms": Json::number(state.time_ms),
    "entities": Json::number(state.entities().length().to_double()),
    "places": Json::number(state.places().length().to_double()),
  })
}

///|
/// 看一个实体 / 地点；找不到时返回错误。
pub fn look_json(state : WorldState, target : String) -> Json raise WorldError {
  match state.find_entity(target) {
    Some(entity) =>
      return Json::object({
        "kind": Json::string("entity"),
        "id": Json::string(entity.id),
        "name": Json::string(entity.name),
        "location": Json::string(entity.location),
        "description": Json::string(entity.description),
      })
    None => ()
  }
  match state.find_place(target) {
    Some(place) =>
      return Json::object({
        "kind": Json::string("place"),
        "id": Json::string(place.id),
        "name": Json::string(place.name),
        "description": Json::string(place.description),
        "neighbors": Json::array(
          place.neighbors.map(fn(item) { Json::string(item) }),
        ),
      })
    None => ()
  }
  raise world_error("找不到目标：\{target}")
}

///|
/// 记录一次行动。
pub fn act_json(
  state : WorldState,
  action : String,
  target~ : String = "",
) -> Json raise WorldError {
  guard action != "" else { raise world_error("action 不能为空") }
  let event = Json::object({
    "type": Json::string("action"),
    "tick": Json::number(state.tick.to_double()),
    "action": Json::string(action),
    "target": Json::string(target),
  })
  state.events().push(event)
  Json::object({
    "ok": Json::boolean(true),
    "tick": Json::number(state.tick.to_double()),
    "action": Json::string(action),
    "target": Json::string(target),
  })
}

///|
/// 在世界里发言。
pub fn say_json(state : WorldState, content : String) -> Json raise WorldError {
  guard content != "" else { raise world_error("content 不能为空") }
  let event = Json::object({
    "type": Json::string("say"),
    "tick": Json::number(state.tick.to_double()),
    "content": Json::string(content),
  })
  state.events().push(event)
  Json::object({
    "ok": Json::boolean(true),
    "tick": Json::number(state.tick.to_double()),
  })
}
