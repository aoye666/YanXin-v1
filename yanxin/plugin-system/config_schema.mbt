///|
/// `manifest.configSchema` 的消费接口：解析字段、生成配置表单描述、校验用户配置。
///
/// `web-console` 用 `config_schema_form_json` 自动生成插件配置页（Q100 双轨的
/// 「简单配置页」）；核心在 `plugin/init` 前用 `validate_plugin_config` 校验用户
/// 配置，避免把不合法配置递进插件进程。只支持 JSON Schema 的常用子集：
/// `type` / `properties` / `required` / `title` / `description` / `default` / `enum`。
pub(all) suberror ConfigError {
  ConfigError(message~ : String)
}

///|
fn config_error(message : String) -> ConfigError {
  ConfigError::ConfigError(message~)
}

///|
/// 表单字段描述（供 web-console 渲染）。
pub struct ConfigField {
  key : String
  label : String
  field_type : String
  required : Bool
  default_value : Json?
  description : String
  enum_values : Array[String]
}

///|
pub fn ConfigField::key(self : ConfigField) -> String {
  self.key
}

///|
pub fn ConfigField::label(self : ConfigField) -> String {
  self.label
}

///|
pub fn ConfigField::field_type(self : ConfigField) -> String {
  self.field_type
}

///|
pub fn ConfigField::required(self : ConfigField) -> Bool {
  self.required
}

///|
pub fn ConfigField::default_value(self : ConfigField) -> Json? {
  self.default_value
}

///|
pub fn ConfigField::description(self : ConfigField) -> String {
  self.description
}

///|
pub fn ConfigField::enum_values(self : ConfigField) -> Array[String] {
  self.enum_values
}

///|
fn schema_object(schema : Json) -> Map[String, Json] raise ConfigError {
  match schema {
    Object(map) => map
    _ => raise config_error("configSchema 顶层必须是对象")
  }
}

///|
/// 解析 manifest 的 `configSchema` 文本；缺省按空对象 schema 处理。
pub fn parse_config_schema(manifest : Manifest) -> Json raise ConfigError {
  let text = manifest.config_schema()
  if text == "" || text == "{}" {
    return Json::object({ "type": Json::string("object"), "properties": Json::object(Map([])), })
  }
  let schema = @json.parse(text) catch {
    _ => raise config_error("插件 \{manifest.id()} 的 configSchema 不是合法 JSON")
  }
  let map = schema_object(schema)
  match map.get("type") {
    Some(String(value)) => {
      if value != "object" {
        raise config_error("configSchema.type 必须是 object，收到 \{value}")
      }
    }
    Some(_) => raise config_error("configSchema.type 必须是字符串")
    None => ()
  }
  match map.get("properties") {
    Some(Object(_)) => ()
    Some(_) => raise config_error("configSchema.properties 必须是对象")
    None => ()
  }
  match map.get("required") {
    Some(Array(items)) =>
      for item in items {
        guard item is String else {
          raise config_error("configSchema.required 必须全是字符串")
        }
      }
    Some(_) => raise config_error("configSchema.required 必须是数组")
    None => ()
  }
  schema
}

///|
/// 取 schema 的 `required` 数组。
fn schema_required(map : Map[String, Json]) -> Array[String] raise ConfigError {
  let out : Array[String] = []
  match map.get("required") {
    Some(Array(items)) =>
      for item in items {
        match item {
          String(value) => out.push(value)
          _ => raise config_error("configSchema.required 必须全是字符串")
        }
      }
    _ => ()
  }
  out
}

///|
/// 取 schema 的 `properties` 对象。
fn schema_properties(
  map : Map[String, Json],
) -> Map[String, Json] raise ConfigError {
  match map.get("properties") {
    Some(Object(value)) => value
    _ => Map([])
  }
}

///|
/// 取字符串字段（缺失返回默认值）。
fn schema_text(map : Map[String, Json], key : String, default~ : String = "") -> String {
  match map.get(key) {
    Some(String(value)) => value
    _ => default
  }
}

///|
/// 把 configSchema 展开成按 key 排序的表单字段列表。
pub fn config_schema_fields(
  manifest : Manifest,
) -> Array[ConfigField] raise ConfigError {
  let schema = parse_config_schema(manifest)
  let root = schema_object(schema)
  let required = schema_required(root)
  let properties = schema_properties(root)
  let out : Array[ConfigField] = []
  for key, raw in properties {
    let field = schema_object(raw)
    let enum_values : Array[String] = []
    match field.get("enum") {
      Some(Array(items)) =>
        for item in items {
          match item {
            String(value) => enum_values.push(value)
            _ => ()
          }
        }
      _ => ()
    }
    out.push({
      key,
      label: schema_text(field, "title", default=key),
      field_type: schema_text(field, "type", default="string"),
      required: required.contains(key),
      default_value: field.get("default"),
      description: schema_text(field, "description"),
      enum_values,
    })
  }
  out.sort_by(fn(a, b) { a.key().lexical_compare(b.key()) })
  out
}

///|
/// 生成给 `web-console` 的配置表单 JSON：`{fields:[...], required:[...]}`。
pub fn config_schema_form_json(manifest : Manifest) -> Json raise ConfigError {
  let root = schema_object(parse_config_schema(manifest))
  let fields = config_schema_fields(manifest)
  let items : Array[Json] = []
  for field in fields {
    let values : Array[Json] = []
    for value in field.enum_values() {
      values.push(Json::string(value))
    }
    let item : Map[String, Json] = Map([
      ("key", Json::string(field.key())),
      ("label", Json::string(field.label())),
      ("type", Json::string(field.field_type())),
      ("required", Json::boolean(field.required())),
      ("description", Json::string(field.description())),
      ("enum", Json::array(values)),
    ])
    match field.default_value() {
      Some(value) => item["default"] = value
      None => ()
    }
    items.push(Json::object(item))
  }
  let required : Array[Json] = []
  for key in schema_required(root) {
    required.push(Json::string(key))
  }
  Json::object({
    "fields": Json::array(items),
    "required": Json::array(required),
  })
}

///|
/// 校验单个字段值是否符合 schema 声明的类型与枚举。
fn validate_field(
  plugin_id : String,
  key : String,
  field_schema : Json,
  value : Json,
) -> Unit raise ConfigError {
  let field = schema_object(field_schema)
  let expected = schema_text(field, "type")
  let type_ok = match expected {
    "" | "string" => value is String(_)
    "number" => value is Number(_, ..)
    "integer" =>
      match value {
        Number(number, ..) => number == number.to_int().to_double()
        _ => false
      }
    "boolean" => value is True || value is False
    "object" => value is Object(_)
    "array" => value is Array(_)
    other => raise config_error("插件 \{plugin_id} 的 configSchema 字段 \{key} 类型不支持：\{other}")
  }
  guard type_ok else {
    raise config_error("插件 \{plugin_id} 的配置字段 \{key} 必须是 \{expected}")
  }
  let enum_values : Array[String] = []
  match field.get("enum") {
    Some(Array(items)) =>
      for item in items {
        match item {
          String(text) => enum_values.push(text)
          _ => ()
        }
      }
    _ => ()
  }
  if enum_values.length() > 0 {
    match value {
      String(text) => {
        if !enum_values.contains(text) {
          raise config_error("插件 \{plugin_id} 的配置字段 \{key} 不在枚举范围内")
        }
      }
      _ => ()
    }
  }
}

///|
/// 在 `plugin/init` 前校验用户配置：必填项、字段类型、枚举值。
///
/// `Json::null()` 视为空配置（核心未传用户配置）；未出现在 `properties` 里的
/// 键允许透传（向前兼容插件新增字段）。
pub fn validate_plugin_config(
  manifest : Manifest,
  config : Json,
) -> Unit raise ConfigError {
  let root = schema_object(parse_config_schema(manifest))
  let required = schema_required(root)
  let properties = schema_properties(root)
  let fields = match config {
    Null => Map([])
    Object(map) => map
    _ => raise config_error("插件 \{manifest.id()} 的配置必须是对象")
  }
  for key in required {
    match fields.get(key) {
      Some(Null) | None =>
        raise config_error("插件 \{manifest.id()} 缺少必填配置：\{key}")
      _ => ()
    }
  }
  for key, value in fields {
    match properties.get(key) {
      Some(field_schema) => validate_field(manifest.id(), key, field_schema, value)
      None => ()
    }
  }
}
