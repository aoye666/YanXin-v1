///|
/// A2A（Agent2Agent）协议错误。
pub(all) suberror A2aError {
  A2aError(message~ : String)
}

///|
pub fn a2a_error(message : String) -> A2aError {
  A2aError::A2aError(message~)
}

///|
fn obj(value : Json) -> Map[String, Json] {
  match value {
    Object(map) => map
    _ => Map([])
  }
}

///|
fn text(map : Map[String, Json], key : String) -> String {
  match map.get(key) {
    Some(String(value)) => value
    _ => ""
  }
}

///|
fn arr(map : Map[String, Json], key : String) -> Array[Json] {
  match map.get(key) {
    Some(Array(list)) => list
    _ => []
  }
}

///|
pub fn A2aError::message(self : A2aError) -> String {
  match self {
    A2aError(message~) => message
  }
}
