///|
/// 轻量 schema，只覆盖配置需要的 JSON 形状。
pub(all) enum Schema {
  String
  Int
  Bool
  Array(Schema)
  Object(Map[String, Schema])
  Optional(Schema)
}

///|
fn kind_name(value : Json) -> String {
  match value {
    Null => "null"
    True | False => "bool"
    Number(_) => "number"
    String(_) => "string"
    Array(_) => "array"
    Object(_) => "object"
  }
}

///|
/// 校验 JSON 是否符合 schema；错误路径用 `a.b.c` 表示。
pub fn validate(
  value : Json,
  schema : Schema,
  path~ : String = "$",
) -> Unit raise ConfigError {
  match schema {
    Optional(inner) =>
      match value {
        Null => ()
        _ => validate(value, inner, path~)
      }
    String =>
      match value {
        String(_) => ()
        _ =>
          raise ConfigError::ConfigError(
            path~,
            detail="期望 string，实际 \{kind_name(value)}",
          )
      }
    Int =>
      match value {
        Number(_) => ()
        _ =>
          raise ConfigError::ConfigError(
            path~,
            detail="期望 number，实际 \{kind_name(value)}",
          )
      }
    Bool =>
      match value {
        True | False => ()
        _ =>
          raise ConfigError::ConfigError(
            path~,
            detail="期望 bool，实际 \{kind_name(value)}",
          )
      }
    Array(item) =>
      match value {
        Array(items) =>
          for i, item_value in items {
            validate(item_value, item, path="\{path}[\{i}]")
          }
        _ =>
          raise ConfigError::ConfigError(
            path~,
            detail="期望 array，实际 \{kind_name(value)}",
          )
      }
    Object(fields) =>
      match value {
        Object(map) =>
          for name, field_schema in fields {
            let child = match map.get(name) {
              Some(v) => v
              None => Json::null()
            }
            let child_path = if path == "$" { name } else { path + "." + name }
            validate(child, field_schema, path=child_path)
          }
        _ =>
          raise ConfigError::ConfigError(
            path~,
            detail="期望 object，实际 \{kind_name(value)}",
          )
      }
  }
}
