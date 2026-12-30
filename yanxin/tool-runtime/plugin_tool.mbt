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

///|
/// 插件声明的 risk 字符串 → `tool-runtime.Risk`（未知按 `Dangerous` 处理，fail-closed）。
pub fn risk_of_plugin_risk(risk : String) -> Risk {
  match risk {
    "read" => Read
    "write" => Write
    "dangerous" => Dangerous
    _ => Dangerous
  }
}

///|
/// 把 `plugin/init` 响应里声明的工具转成 `PluginToolSpec`。
pub fn plugin_tool_specs(
  proc : @plugin-system.PluginProcess,
) -> Array[PluginToolSpec] {
  let specs : Array[PluginToolSpec] = []
  for info in proc.tools() {
    specs.push(
      PluginToolSpec::new(
        info.name(),
        info.description(),
        risk=risk_of_plugin_risk(info.risk()),
        parameters=info.parameters(),
      ),
    )
  }
  specs
}

///|
/// 生产接线点：把一个已启动的插件进程声明的全部工具注册进统一 `ToolRegistry`。
///
/// 用法（与 `web-console.capabilities.build_builtin_tools` 同为工具表构造处）：
/// ```
/// let proc = @plugin-system.boot_plugin(group, manifest, data_dir, config, services~)
/// let count = @tool-runtime.register_plugin_process(registry, proc)
/// // 再用 engine_risk_of(tool.risk()) 把 Tool 映射成 @agent-engine.RegisteredTool，
/// // handler 走 @tool-runtime.execute_gated(registry, gate, name, args, workspace)，
/// // Agent 无感调用（spec Success Criteria 6 / 8）。
/// ```
///
/// 返回注册数量；插件卸载时按 `proc.tools()` 调 `unregister_plugin_tool_names` 摘除。
pub fn register_plugin_process(
  registry : ToolRegistry,
  proc : @plugin-system.PluginProcess,
) -> Int32 {
  let specs = plugin_tool_specs(proc)
  register_plugin_tools(registry, proc, proc.manifest().id(), specs)
}

///|
/// 卸载插件时从统一注册表摘除 `plugin.<plugin_id>.<tool>` 工具。
pub fn unregister_plugin_tool_names(
  registry : ToolRegistry,
  plugin_id : String,
  specs : Array[PluginToolSpec],
) -> Unit {
  for spec in specs {
    registry.unregister("plugin." + plugin_id + "." + spec.name)
  }
}
