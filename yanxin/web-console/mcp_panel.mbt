///|
/// MCP Server 管理：读写 `config.yml` 的 `mcp.servers`，并支持「测试连接」
/// （连上去拉一次 tools/list，把工具名回显给用户）。
///
/// 为什么不放数据库：MCP Server 是进程/网络配置，和 providers 一样属于
/// 「部署配置」，写进 config.yml 才能被命令行侧复用，也能直接看 diff。

///|
/// 读 `mcp.servers`（解析失败给空数组）。
async fn load_mcp(data_dir : String) -> Array[@tool-runtime.McpServerConfig] {
  let root = load_root(data_dir)
  @tool-runtime.parse_mcp_servers(root)
}

///|
/// 列出 MCP Server（不回显 header 值）。
pub async fn list_mcp_servers(data_dir : String) -> Array[Json] {
  let out : Array[Json] = []
  for server in load_mcp(data_dir) {
    out.push(@tool-runtime.mcp_server_to_json(server))
  }
  out
}

///|
/// 新增/更新一个 MCP Server。
pub async fn save_mcp_server(
  data_dir : String,
  name : String,
  transport : String,
  command : String,
  args_text : String,
  url : String,
  headers_text : String,
  risk : String,
  enabled : Bool,
) -> ConfigResult {
  guard name != "" else { return ConfigErr("名称不能为空") }
  let transport = if transport == "" { "stdio" } else { transport }
  guard transport == "stdio" || transport == "http" else {
    return ConfigErr("transport 只支持 stdio / http")
  }
  if transport == "stdio" {
    guard command != "" else { return ConfigErr("stdio 需要填 command") }
  } else {
    guard url != "" else { return ConfigErr("http 需要填 url") }
  }
  let risk = match risk {
    "" => "read"
    value => value
  }
  guard risk == "read" || risk == "write" || risk == "dangerous" else {
    return ConfigErr("risk 只支持 read / write / dangerous")
  }
  // args：按空格切（也接受逗号分隔），空串 = 无参数
  let args : Array[Json] = []
  for raw in args_text.split(",") {
    for part in raw.to_owned().split(" ") {
      let item = part.trim()
      if item != "" {
        args.push(Json::string(item.to_owned()))
      }
    }
  }
  // headers："Key: Value" 每行一条
  let headers : Map[String, Json] = Map([])
  for raw_line in headers_text.split("\n") {
    let line : String = raw_line.to_owned()
    let trimmed = line.trim()
    if trimmed == "" {
      continue
    }
    match trimmed.find(":") {
      Some(index) => {
        let key = trimmed[:index].to_owned().trim().to_owned()
        let value = trimmed[index + 1:].to_owned().trim().to_owned()
        if key != "" {
          headers[key] = Json::string(value)
        }
      }
      None => ()
    }
  }
  let entry = Json::object({
    "name": Json::string(name),
    "transport": Json::string(transport),
    "command": Json::string(command),
    "args": Json::array(args),
    "url": Json::string(url),
    "headers": Json::object(headers),
    "enabled": Json::boolean(enabled),
    "risk": Json::string(risk),
  })
  let root = load_root(data_dir)
  let merged = root_map(root)
  let mcp = match merged.get("mcp") {
    Some(Object(inner)) => inner
    _ => Map([])
  }
  let existing = match mcp.get("servers") {
    Some(Array(list)) => list
    _ => []
  }
  let next : Array[Json] = []
  for item in existing {
    let item_name = match item {
      Object(fields) =>
        match fields.get("name") {
          Some(String(value)) => value
          _ => ""
        }
      _ => ""
    }
    if item_name != name {
      next.push(item)
    }
  }
  next.push(entry)
  mcp["servers"] = Json::array(next)
  merged["mcp"] = Json::object(mcp)
  @config.save_yaml_file(config_path(data_dir), Json::object(merged)) catch {
    _ => return ConfigErr("写入 config.yml 失败")
  }
  ConfigOk(Json::array(next))
}

///|
/// 删除一个 MCP Server。
pub async fn delete_mcp_server(
  data_dir : String,
  name : String,
) -> ConfigResult {
  let root = load_root(data_dir)
  let merged = root_map(root)
  let mcp = match merged.get("mcp") {
    Some(Object(inner)) => inner
    _ => return ConfigErr("配置里没有 mcp 段")
  }
  let existing = match mcp.get("servers") {
    Some(Array(list)) => list
    _ => []
  }
  let next : Array[Json] = []
  let mut removed = false
  for item in existing {
    let item_name = match item {
      Object(fields) =>
        match fields.get("name") {
          Some(String(value)) => value
          _ => ""
        }
      _ => ""
    }
    if item_name == name {
      removed = true
    } else {
      next.push(item)
    }
  }
  if !removed {
    return ConfigErr("没有这个 MCP Server：\{name}")
  }
  mcp["servers"] = Json::array(next)
  merged["mcp"] = Json::object(mcp)
  @config.save_yaml_file(config_path(data_dir), Json::object(merged)) catch {
    _ => return ConfigErr("写入 config.yml 失败")
  }
  ConfigOk(Json::array(next))
}

///|
/// 测试连接：真正连一次并拉 tools/list，返回工具名与数量。
///
/// stdio 需要 TaskGroup 才能 spawn，所以这里自己开一个 group，
/// 测完立刻关掉子进程。
pub async fn test_mcp_server(data_dir : String, name : String) -> ConfigResult {
  let servers = load_mcp(data_dir)
  let server = match find_mcp(servers, name) {
    Some(value) => value
    None => return ConfigErr("没有这个 MCP Server：\{name}")
  }
  let names_ref : Ref[Array[Json]] = Ref([])
  let error_ref : Ref[String] = Ref("")
  @async.with_task_group(group => {
    match list_mcp_tool_names(group, server) {
      Ok(items) => names_ref.val = items
      Err(message) => error_ref.val = message
    }
  })
  if error_ref.val != "" {
    return ConfigErr(error_ref.val)
  }
  ConfigOk(Json::array(names_ref.val))
}

///|
fn find_mcp(
  servers : Array[@tool-runtime.McpServerConfig],
  name : String,
) -> @tool-runtime.McpServerConfig? {
  for server in servers {
    if server.name == name {
      return Some(server)
    }
  }
  None
}

///|
/// 连一次并拉工具名；结果用 Result 承载，避免 async 闭包里的错误类型外泄。
async fn list_mcp_tool_names(
  group : @async.TaskGroup[Unit],
  server : @tool-runtime.McpServerConfig,
) -> Result[Array[Json], String] {
  if server.transport == "http" {
    let client = @tool-runtime.McpHttpClient::new(
      server.url,
      headers=server.headers,
    ) catch {
      _ => return Err("创建 MCP HTTP 客户端失败")
    }
    ignore(client.initialize() catch { _ => return Err("MCP 初始化失败") })
    let tools = client.list_tools() catch {
      _ => return Err("拉取工具列表失败")
    }
    Ok(tool_names(tools))
  } else {
    let client = @tool-runtime.McpClient::connect(
      group,
      server.command,
      server.args,
    ) catch {
      _ => return Err("启动 MCP Server 失败：${server.command}")
    }
    ignore(client.initialize() catch { _ => return Err("MCP 初始化失败") })
    let tools = client.list_tools() catch {
      _ => return Err("拉取工具列表失败")
    }
    let names = tool_names(tools)
    client.close()
    Ok(names)
  }
}

///|
fn tool_names(tools : Array[Json]) -> Array[Json] {
  let names : Array[Json] = []
  for tool in tools {
    match tool {
      Object(fields) =>
        match fields.get("name") {
          Some(String(name)) => names.push(Json::string(name))
          _ => ()
        }
      _ => ()
    }
  }
  names
}
