///|
/// 取字符串字段；缺失或类型不对返回空串。
pub fn json_string(value : Json, key : String) -> String {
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
/// 取整数字段；缺失或类型不对返回 `default`。
pub fn json_int(value : Json, key : String, default~ : Int32 = 0) -> Int32 {
  match value {
    Object(map) =>
      match map.get(key) {
        Some(Number(number, ..)) => number.to_int()
        _ => default
      }
    _ => default
  }
}

///|
/// 取浮点字段；缺失或类型不对返回 `default`。
pub fn json_double(value : Json, key : String, default~ : Double = 0.0) -> Double {
  match value {
    Object(map) =>
      match map.get(key) {
        Some(Number(number, ..)) => number
        _ => default
      }
    _ => default
  }
}

///|
/// 取布尔字段；缺失或类型不对返回 `default`。
pub fn json_bool(value : Json, key : String, default~ : Bool = false) -> Bool {
  match value {
    Object(map) =>
      match map.get(key) {
        Some(True) => true
        Some(False) => false
        _ => default
      }
    _ => default
  }
}

///|
/// 取任意字段；缺失返回 `null`。
pub fn json_field(value : Json, key : String) -> Json {
  match value {
    Object(map) =>
      match map.get(key) {
        Some(item) => item
        None => Json::null()
      }
    _ => Json::null()
  }
}

///|
/// 取字符串数组字段；缺失或类型不对返回空数组。
pub fn json_string_array(value : Json, key : String) -> Array[String] {
  let result : Array[String] = []
  match value {
    Object(map) =>
      match map.get(key) {
        Some(Array(items)) =>
          for item in items {
            match item {
              String(text) => result.push(text)
              _ => ()
            }
          }
        _ => ()
      }
    _ => ()
  }
  result
}

///|
/// 字符串数组转 JSON。
pub fn strings_json(items : Array[String]) -> Json {
  Json::array(items.map(fn(item) { Json::string(item) }))
}
