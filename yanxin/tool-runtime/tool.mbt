///|
/// 工具错误。
pub(all) suberror ToolError {
  ToolError(message~ : String)
}

///|
fn tool_error(message : String) -> ToolError {
  ToolError::ToolError(message~)
}

///|
/// 工具风险等级（与 `agent-engine` 的审批门一致）。
///
/// 这里**独立定义**（不 import `agent-engine`），避免 `tool-runtime` ↔ `agent-engine`
/// 的循环依赖；执行入口由调用方把 `Risk` 映射到审批门。
pub(all) enum Risk {
  Read
  Write
  Dangerous
}

///|
pub fn Risk::to_string(self : Risk) -> String {
  match self {
    Read => "read"
    Write => "write"
    Dangerous => "dangerous"
  }
}

///|
/// 一个工具：名字 + 描述 + 参数 schema + 风险 + 执行器。
///
/// `handler` 是 async 的（文件/进程/网络工具都需要异步 IO）；
/// 参数与返回值都是 `Json`，保持与 MCP / 插件的统一。
pub struct Tool {
  name : String
  description : String
  parameters : String
  risk : Risk
  handler : async (Json) -> Json
}

///|
pub fn Tool::new(
  name : String,
  description : String,
  risk : Risk,
  handler : async (Json) -> Json,
  parameters~ : String = "{}",
) -> Tool {
  { name, description, risk, handler, parameters, }
}

///|
pub fn Tool::name(self : Tool) -> String {
  self.name
}

///|
pub fn Tool::description(self : Tool) -> String {
  self.description
}

///|
pub fn Tool::parameters(self : Tool) -> String {
  self.parameters
}

///|
pub fn Tool::risk(self : Tool) -> Risk {
  self.risk
}

///|
/// 执行工具；参数校验交给 handler 自己（不同工具 schema 不同）。
pub async fn Tool::call(self : Tool, args : Json) -> Json raise ToolError {
  (self.handler)(args) catch {
    _ => raise tool_error("工具执行失败：\{self.name}")
  }
}

///|
/// 取 JSON 对象里的字符串字段；缺失返回默认值。
pub fn arg_string(args : Json, key : String, default~ : String = "") -> String {
  match args {
    Object(map) =>
      match map.get(key) {
        Some(String(value)) => value
        _ => default
      }
    _ => default
  }
}

///|
/// 取 JSON 对象里的整数字段；缺失返回默认值。
pub fn arg_int(args : Json, key : String, default~ : Int32 = 0) -> Int32 {
  match args {
    Object(map) =>
      match map.get(key) {
        Some(Number(value, ..)) => value.to_int()
        _ => default
      }
    _ => default
  }
}

///|
/// 取工具参数里的 `timeout_ms`（毫秒）；缺省或非正数回落 30s。
///
/// 所有内置工具共用这一条约定，与 `shell` / `http_get` 对齐。
pub fn arg_timeout_ms(args : Json) -> Int32 {
  let value = arg_int(
    args,
    "timeout_ms",
    default=DEFAULT_TOOL_TIMEOUT_MS,
  )
  if value <= 0 {
    DEFAULT_TOOL_TIMEOUT_MS
  } else {
    value
  }
}

///|
/// 构造成功结果。
pub fn ok_result(value : Json) -> Json {
  Json::object({ "ok": Json::boolean(true), "result": value })
}

///|
/// 构造错误结果。
pub fn err_result(message : String) -> Json {
  Json::object({ "ok": Json::boolean(false), "error": Json::string(message) })
}
