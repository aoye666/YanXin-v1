///|
/// 插件工具元数据（来自插件 manifest 或 `tool/register` 响应）。
pub struct PluginToolSpec {
  name : String
  description : String
  risk : Risk
  parameters : String
}

///|
pub fn PluginToolSpec::new(
  name : String,
  description : String,
  risk~ : Risk = Write,
  parameters~ : String = "{}",
) -> PluginToolSpec {
  { name, description, risk, parameters, }
}

///|
/// 注册一个插件工具：转发到插件的 `tool/call` RPC。
///
/// 注册名统一前缀 `plugin.<plugin_id>.<tool>`，与内置工具、MCP 工具同表；
/// Agent 只看到统一的工具列表。
pub fn register_plugin_tool(
  registry : ToolRegistry,
  proc : @plugin-system.PluginProcess,
  plugin_id : String,
  spec : PluginToolSpec,
) -> Unit {
  let full_name = "plugin." + plugin_id + "." + spec.name
  let handler : async (Json) -> Json = async fn(args) {
    @plugin-system.call_tool(proc, spec.name, args) catch {
      _ => err_result("插件工具调用失败：\{full_name}")
    }
  }
  registry.upsert(
    Tool::new(
      full_name,
      spec.description,
      spec.risk,
      handler,
      parameters=spec.parameters,
    ),
  )
}

///|
/// 批量注册插件工具，返回注册数量。
pub fn register_plugin_tools(
  registry : ToolRegistry,
  proc : @plugin-system.PluginProcess,
  plugin_id : String,
  specs : Array[PluginToolSpec],
) -> Int32 {
  for spec in specs {
    register_plugin_tool(registry, proc, plugin_id, spec)
  }
  specs.length()
}
