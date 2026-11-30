///|
/// 深度合并两个 JSON 对象：override_value 覆盖 base；对象递归合并，数组与标量整体替换。
pub fn merge(base : Json, override_value : Json) -> Json {
  match (base, override_value) {
    (Object(base_map), Object(override_value_map)) => {
      let result : Map[String, Json] = Map([])
      for key, value in base_map {
        result[key] = value
      }
      for key, value in override_value_map {
        match result.get(key) {
          Some(existing) => result[key] = merge(existing, value)
          None => result[key] = value
        }
      }
      Json::object(result)
    }
    _ => override_value
  }
}
