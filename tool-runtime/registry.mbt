///|
/// 工具注册表：名字 → Tool。
///
/// 内置工具、MCP 工具、插件工具都注册到这里；Agent 只看到统一的列表。
pub struct ToolRegistry {
  tools : Map[String, Tool]
}

///|
pub fn ToolRegistry::new() -> ToolRegistry {
  { tools: Map([]), }
}

///|
/// 注册工具；重名报错（避免静默覆盖）。
pub fn ToolRegistry::register(
  self : ToolRegistry,
  tool : Tool,
) -> Unit raise ToolError {
  guard self.tools.get(tool.name()) is None else {
    raise tool_error("工具已存在：\{tool.name()}")
  }
  self.tools[tool.name()] = tool
}

///|
/// 注册或覆盖（MCP 重连时用）。
pub fn ToolRegistry::upsert(self : ToolRegistry, tool : Tool) -> Unit {
  self.tools[tool.name()] = tool
}

///|
pub fn ToolRegistry::get(self : ToolRegistry, name : String) -> Tool? {
  self.tools.get(name)
}

///|
pub fn ToolRegistry::has(self : ToolRegistry, name : String) -> Bool {
  self.tools.get(name) is Some(_)
}

///|
/// 列出全部工具（按名字排序）。
pub fn ToolRegistry::list(self : ToolRegistry) -> Array[Tool] {
  let tools : Array[Tool] = []
  for _name, tool in self.tools {
    tools.push(tool)
  }
  tools.sort_by(fn(a, b) { a.name().compare(b.name()) })
  tools
}

///|
pub fn ToolRegistry::count(self : ToolRegistry) -> Int32 {
  self.tools.length()
}

///|
/// 卸载一个工具（插件卸载时用）。
pub fn ToolRegistry::unregister(self : ToolRegistry, name : String) -> Unit {
  self.tools.remove(name)
}
