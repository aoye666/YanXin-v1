///|
/// 世界插件错误。
pub(all) suberror WorldError {
  WorldError(message~ : String)
}

///|
pub fn world_error(message : String) -> WorldError {
  WorldError::WorldError(message~)
}

///|
/// 一个世界实体（人 / 动物 / 物品 / 地点附属物）。
pub struct Entity {
  id : String
  name : String
  kind : String
  location : String
  description : String
  state : Json
}

///|
pub fn Entity::new(
  id : String,
  name : String,
  kind~ : String = "npc",
  location~ : String = "",
  description~ : String = "",
  state~ : Json = Json::null(),
) -> Entity {
  { id, name, kind, location, description, state, }
}

///|
pub fn Entity::to_json(self : Entity) -> Json {
  Json::object({
    "id": Json::string(self.id),
    "name": Json::string(self.name),
    "kind": Json::string(self.kind),
    "location": Json::string(self.location),
    "description": Json::string(self.description),
    "state": self.state,
  })
}

///|
/// 一个地点。
pub struct Place {
  id : String
  name : String
  description : String
  neighbors : Array[String]
}

///|
pub fn Place::new(
  id : String,
  name : String,
  description~ : String = "",
  neighbors~ : Array[String] = [],
) -> Place {
  { id, name, description, neighbors, }
}

///|
pub fn Place::to_json(self : Place) -> Json {
  let neighbors : Array[Json] = []
  for item in self.neighbors {
    neighbors.push(Json::string(item))
  }
  Json::object({
    "id": Json::string(self.id),
    "name": Json::string(self.name),
    "description": Json::string(self.description),
    "neighbors": Json::array(neighbors),
  })
}

///|
/// 世界状态：tick、时间、实体、地点、事件流。
pub struct WorldState {
  mut tick : Int32
  mut time_ms : Double
  entities : Array[Entity]
  places : Array[Place]
  events : Array[Json]
}

///|
pub fn WorldState::new() -> WorldState {
  { tick: 0, time_ms: 0.0, entities: [], places: [], events: [], }
}

///|
pub fn WorldState::add_entity(self : WorldState, entity : Entity) -> Unit {
  self.entities.push(entity)
}

///|
pub fn WorldState::add_place(self : WorldState, place : Place) -> Unit {
  self.places.push(place)
}

///|
pub fn WorldState::entities(self : WorldState) -> Array[Entity] {
  self.entities
}

///|
pub fn WorldState::places(self : WorldState) -> Array[Place] {
  self.places
}

///|
pub fn WorldState::events(self : WorldState) -> Array[Json] {
  self.events
}

///|
pub fn WorldState::find_entity(self : WorldState, id : String) -> Entity? {
  for entity in self.entities {
    if entity.id == id || entity.name == id {
      return Some(entity)
    }
  }
  None
}

///|
pub fn WorldState::find_place(self : WorldState, id : String) -> Place? {
  for place in self.places {
    if place.id == id || place.name == id {
      return Some(place)
    }
  }
  None
}

///|
pub fn WorldState::to_json(self : WorldState) -> Json {
  let entities : Array[Json] = []
  for entity in self.entities {
    entities.push(entity.to_json())
  }
  let places : Array[Json] = []
  for place in self.places {
    places.push(place.to_json())
  }
  Json::object({
    "tick": Json::number(self.tick.to_double()),
    "time_ms": Json::number(self.time_ms),
    "entities": Json::array(entities),
    "places": Json::array(places),
    "events": Json::array(self.events),
  })
}

///|
fn json_string(value : Json, key : String) -> String {
  match value {
    Object(map) =>
      match map.get(key) {
        Some(String(text)) => text
        _ => ""
      }
    _ => ""
  }
}

///|
/// 从 JSON 恢复世界状态。
pub fn WorldState::from_json(value : Json) -> WorldState raise WorldError {
  let map = match value {
    Object(map) => map
    _ => raise world_error("世界状态不是对象")
  }
  let state = WorldState::new()
  state.tick = match map.get("tick") {
    Some(Number(number, ..)) => number.to_int()
    _ => 0
  }
  state.time_ms = match map.get("time_ms") {
    Some(Number(number, ..)) => number
    _ => 0.0
  }
  match map.get("entities") {
    Some(Array(items)) =>
      for item in items {
        state.entities.push(
          Entity::new(
            json_string(item, "id"),
            json_string(item, "name"),
            kind=json_string(item, "kind"),
            location=json_string(item, "location"),
            description=json_string(item, "description"),
            state=match item {
              Object(fields) =>
                match fields.get("state") {
                  Some(value) => value
                  None => Json::null()
                }
              _ => Json::null()
            },
          ),
        )
      }
    _ => ()
  }
  match map.get("places") {
    Some(Array(items)) =>
      for item in items {
        let neighbors : Array[String] = []
        match item {
          Object(fields) =>
            match fields.get("neighbors") {
              Some(Array(values)) =>
                for value in values {
                  match value {
                    String(text) => neighbors.push(text)
                    _ => ()
                  }
                }
              _ => ()
            }
          _ => ()
        }
        state.places.push(
          Place::new(
            json_string(item, "id"),
            json_string(item, "name"),
            description=json_string(item, "description"),
            neighbors~,
          ),
        )
      }
    _ => ()
  }
  match map.get("events") {
    Some(Array(items)) =>
      for item in items {
        state.events.push(item)
      }
    _ => ()
  }
  state
}
