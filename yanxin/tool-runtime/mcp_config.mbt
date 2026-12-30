///|
/// MCP Server 配置：一条记录对应 `config.yml` 的 `mcp.servers[i]`。
///
/// 三种传输（与 SPEC-tool-runtime.md 对齐）：
/// - `stdio`：`command` + `args`，spawn 子进程；
/// - `sse`：`url`（旧版 SSE 传输，先 GET 建立事件流，再 POST 到 `endpoint` 事件给的地址）；
/// - `http`：`url`（Streamable HTTP），可选自定义 `headers`（也是只给 `url` 时的默认值）。
pub(all) struct McpServerConfig {
  name : String
  transport : String
  command : String
  args : Array[String]
  url : String
  headers : Array[(String, String)]
  enabled : Bool
  risk : String
}

///|
/// 解析 `mcp.servers`。缺字段给安全默认值；没有 `mcp` 段返回空数组。
pub fn parse_mcp_servers(root : Json) -> Array[McpServerConfig] {
  let root_map = json_object(root)
  let mcp = json_object(map_or_empty(root_map, "mcp"))
  let out : Array[McpServerConfig] = []
  for item in json_array(map_or_empty(mcp, "servers")) {
    let fields = json_object(item)
    let name = json_text(fields, "name")
    if name == "" {
      continue
    }
    let transport = match json_text(fields, "transport") {
      "" => if json_text(fields, "url") != "" { "http" } else { "stdio" }
      value => value
    }
    let args : Array[String] = []
    for arg in json_array(fields.get("args") |> Option::unwrap_or(Json::null())) {
      match arg {
        String(text) => args.push(text)
        _ => ()
      }
    }
    let headers : Array[(String, String)] = []
    match fields.get("headers") {
      Some(Object(map)) =>
        for key, value in map {
          match value {
            String(text) => headers.push((key, text))
            _ => ()
          }
        }
      _ => ()
    }
    out.push({
      name,
      transport,
      command: json_text(fields, "command"),
      args,
      url: json_text(fields, "url"),
      headers,
      enabled: match fields.get("enabled") {
        Some(False) => false
        _ => true
      },
      risk: match json_text(fields, "risk") {
        "" => "read"
        value => value
      },
    })
  }
  out
}

///|
fn json_object(value : Json) -> Map[String, Json] {
  match value {
    Object(map) => map
    _ => Map([])
  }
}

///|
fn map_or_empty(map : Map[String, Json], key : String) -> Json {
  match map.get(key) {
    Some(value) => value
    None => Json::null()
  }
}

///|
fn json_text(map : Map[String, Json], key : String) -> String {
  match map.get(key) {
    Some(String(value)) => value
    _ => ""
  }
}

///|
fn json_array(value : Json) -> Array[Json] {
  match value {
    Array(list) => list
    _ => []
  }
}

///|
/// 把配置转回 JSON（面板回显用；不返 headers 值，避免把密钥回显到页面）。
pub fn mcp_server_to_json(config : McpServerConfig) -> Json {
  let args : Array[Json] = []
  for arg in config.args {
    args.push(Json::string(arg))
  }
  let header_names : Array[Json] = []
  for pair in config.headers {
    let (name, _value) = pair
    header_names.push(Json::string(name))
  }
  Json::object({
    "name": Json::string(config.name),
    "transport": Json::string(config.transport),
    "command": Json::string(config.command),
    "args": Json::array(args),
    "url": Json::string(config.url),
    "header_names": Json::array(header_names),
    "enabled": Json::boolean(config.enabled),
    "risk": Json::string(config.risk),
  })
}

///|
pub fn McpError::message(self : McpError) -> String {
  match self {
    McpError(message~) => message
  }
}
