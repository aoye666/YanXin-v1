///|
/// 官方插件的版本号（与 yanzhi 模块版本一致）。
pub const PLUGIN_VERSION : String = "0.1.0"

///|
/// 按 plugin-system 的 manifest 格式拼一个 manifest。
///
/// - `apiVersion` 直接取宿主的 `HOST_API_VERSION`，不写死字符串；
/// - `entry` 只声明 `linux-x64`（第一版只发布 Linux x64，Q101），
///   其它平台会在校验时明确报「缺少当前平台的可执行文件」；
/// - `configSchema` 缺省是空 properties 的 object。
pub fn plugin_manifest(
  id : String,
  entry~ : String,
  permissions~ : Array[String] = [],
  capabilities~ : Array[String] = [],
  config_schema~ : Json = empty_config_schema(),
) -> Json {
  Json::object({
    "id": Json::string(id),
    "version": Json::string(PLUGIN_VERSION),
    "apiVersion": Json::string(@plugin-system.HOST_API_VERSION),
    "type": Json::string("native"),
    "entry": Json::object({ "linux-x64": Json::string(entry) }),
    "permissions": Json::array(permissions.map(fn(item) { Json::string(item) })),
    "capabilities": Json::array(capabilities.map(fn(item) { Json::string(item) })),
    "configSchema": config_schema,
  })
}

///|
/// 没有可配置项时的 configSchema。
pub fn empty_config_schema() -> Json {
  config_schema([])
}

///|
/// 由属性列表拼一个 `type=object` 的 configSchema（控制台据此自动生成表单）。
pub fn config_schema(properties : Array[(String, Json)]) -> Json {
  let map : Map[String, Json] = Map([])
  for pair in properties {
    map[pair.0] = pair.1
  }
  Json::object({ "type": Json::string("object"), "properties": Json::object(map) })
}

///|
/// 字符串配置项。
pub fn string_property(
  title : String,
  description : String,
  default~ : String = "",
) -> Json {
  Json::object({
    "type": Json::string("string"),
    "title": Json::string(title),
    "description": Json::string(description),
    "default": Json::string(default),
  })
}

///|
/// 整数配置项（可带上下界）。
pub fn integer_property(
  title : String,
  description : String,
  default~ : Int32 = 0,
  minimum~ : Int32? = None,
  maximum~ : Int32? = None,
) -> Json {
  let fields : Map[String, Json] = Map([
    ("type", Json::string("integer")),
    ("title", Json::string(title)),
    ("description", Json::string(description)),
    ("default", Json::number(default.to_double())),
  ])
  match minimum {
    Some(value) => fields["minimum"] = Json::number(value.to_double())
    None => ()
  }
  match maximum {
    Some(value) => fields["maximum"] = Json::number(value.to_double())
    None => ()
  }
  Json::object(fields)
}

///|
/// 布尔配置项。
pub fn boolean_property(
  title : String,
  description : String,
  default~ : Bool = false,
) -> Json {
  Json::object({
    "type": Json::string("boolean"),
    "title": Json::string(title),
    "description": Json::string(description),
    "default": Json::boolean(default),
  })
}

///|
/// 字符串数组配置项。
pub fn string_array_property(title : String, description : String) -> Json {
  Json::object({
    "type": Json::string("array"),
    "title": Json::string(title),
    "description": Json::string(description),
    "items": Json::object({ "type": Json::string("string") }),
  })
}
