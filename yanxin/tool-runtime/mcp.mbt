///|
/// MCP 客户端错误。
pub(all) suberror McpError {
  McpError(message~ : String)
}

///|
fn mcp_error(message : String) -> McpError {
  McpError::McpError(message~)
}

///|
/// 一个 MCP stdio 客户端：spawn Server 子进程，JSON-RPC 按行收发。
///
/// 生命周期绑定到调用方的 `TaskGroup`：group 结束时子进程被取消。
pub struct McpClient {
  process : @proc.Process
  writer : @proc.WriteToProcess
  reader : @proc.ReadFromProcess
  mut next_id : Int32
}

///|
/// 连接一个 stdio MCP Server：`cmd args...`。
pub async fn McpClient::connect(
  group : @async.TaskGroup[Unit],
  cmd : String,
  args : Array[String],
) -> McpClient raise McpError {
  guard cmd != "" else { raise mcp_error("MCP Server 命令不能为空") }
  let (stdin_input, stdin_output) = @proc.write_to_process() catch {
    _ => raise mcp_error("创建 MCP stdin 管道失败")
  }
  let (stdout_input, stdout_output) = @proc.read_from_process() catch {
    _ => raise mcp_error("创建 MCP stdout 管道失败")
  }
  // no_wait=true 很关键：默认 false 时任务组会一直等到子进程退出，
  // 对话请求就会挂住；true 表示组结束时自动终止子进程。
  let process = @proc.spawn(
    group,
    cmd,
    args,
    stdin=stdin_input,
    stdout=stdout_output,
    no_wait=true,
  ) catch {
    _ => raise mcp_error("启动 MCP Server 失败：\{cmd}")
  }
  { process, writer: stdin_output, reader: stdout_input, next_id: 1, }
}

///|
pub fn McpClient::pid(self : McpClient) -> Int32 {
  self.process.pid
}

///|
async fn McpClient::send(
  self : McpClient,
  payload : Json,
) -> Unit raise McpError {
  let text = payload.stringify() + "\n"
  self.writer.write(@utf8.encode(text)) catch {
    _ => raise mcp_error("写入 MCP Server 失败")
  }
}

///|
async fn McpClient::notify(
  self : McpClient,
  method : String,
  params : Json,
) -> Unit raise McpError {
  self.send(
    Json::object({
      "jsonrpc": Json::string("2.0"),
      "method": Json::string(method),
      "params": params,
    }),
  ) catch {
    e => raise e
  }
}

///|
async fn McpClient::read_message(self : McpClient) -> Json raise McpError {
  let line = self.reader.read_until("\n") catch {
    _ => raise mcp_error("读取 MCP 响应失败")
  }
  match line {
    Some(text) => {
      let trimmed = text.trim()
      guard trimmed != "" else { raise mcp_error("MCP 响应为空") }
      @json.parse(trimmed) catch {
        _ => raise mcp_error("MCP 响应不是合法 JSON：\{trimmed}")
      }
    }
    None => raise mcp_error("MCP Server 已断开")
  }
}

///|
/// 发一个带 id 的请求，等待同 id 的响应（跳过通知与日志行）。
async fn McpClient::request(
  self : McpClient,
  method : String,
  params : Json,
) -> Json raise McpError {
  let id = self.next_id
  self.next_id = self.next_id + 1
  self.send(
    Json::object({
      "jsonrpc": Json::string("2.0"),
      "id": Json::number(id.to_double()),
      "method": Json::string(method),
      "params": params,
    }),
  ) catch {
    e => raise e
  }
  for i = 0; i < 10; i = i + 1 {
    let message = self.read_message() catch { e => raise e }
    match message {
      Object(map) => {
        let matches_id = match map.get("id") {
          Some(Number(value, ..)) => value.to_int() == id
          _ => false
        }
        if matches_id {
          match map.get("error") {
            Some(error) => raise mcp_error("MCP 错误：\{error.stringify()}")
            None => ()
          }
          match map.get("result") {
            Some(result) => return result
            None => raise mcp_error("MCP 响应缺少 result")
          }
        }
      }
      _ => ()
    }
  }
  raise mcp_error("MCP 响应超时：\{method}")
}

///|
/// 初始化握手：initialize + notifications/initialized。
pub async fn McpClient::initialize(self : McpClient) -> Json raise McpError {
  let params = Json::object({
    "protocolVersion": Json::string("2024-11-05"),
    "capabilities": Json::object({}),
    "clientInfo": Json::object({
      "name": Json::string("yanxin"),
      "version": Json::string("0.1.0"),
    }),
  })
  let result = self.request("initialize", params) catch { e => raise e }
  self.notify("notifications/initialized", Json::null()) catch {
    e => raise e
  }
  result
}

///|
/// 拉取工具列表（原始 JSON 数组，每项含 name/description/inputSchema）。
pub async fn McpClient::list_tools(
  self : McpClient,
) -> Array[Json] raise McpError {
  let result = self.request("tools/list", Json::object({})) catch {
    e => raise e
  }
  match result {
    Object(map) =>
      match map.get("tools") {
        Some(Array(tools)) => tools
        _ => []
      }
    _ => []
  }
}

///|
/// 调用一个 MCP 工具。
pub async fn McpClient::call_tool(
  self : McpClient,
  name : String,
  args : Json,
) -> Json raise McpError {
  self.request(
    "tools/call",
    Json::object({ "name": Json::string(name), "arguments": args }),
  )
}

///|
/// 关闭客户端：关闭管道并取消子进程。
pub fn McpClient::close(self : McpClient) -> Unit {
  self.writer.close()
  self.reader.close()
  self.process.cancel()
}

///|
/// 把 MCP Server 的工具注册进统一注册表（名字前缀 `mcp.<server>.<tool>`）。
///
/// 返回注册数量。工具默认按 `Read` 处理；需要审批的 Server 由调用方传 `risk`。
pub async fn register_mcp_tools(
  registry : ToolRegistry,
  client : McpClient,
  server_name : String,
  risk~ : Risk = Read,
) -> Int32 raise McpError {
  let tools = client.list_tools() catch { e => raise e }
  let mut count = 0
  for tool in tools {
    let name = arg_string(tool, "name")
    if name == "" {
      continue
    }
    let description = arg_string(tool, "description")
    let parameters = match tool {
      Object(map) =>
        match map.get("inputSchema") {
          Some(schema) => schema.stringify()
          None => "{}"
        }
      _ => "{}"
    }
    let full_name = "mcp." + server_name + "." + name
    let handler : async (Json) -> Json = async fn(args) {
      client.call_tool(name, args) catch {
        _ => err_result("MCP 工具调用失败：\{full_name}")
      }
    }
    registry.upsert(
      Tool::new(full_name, description, risk, handler, parameters~),
    )
    count = count + 1
  }
  count
}
