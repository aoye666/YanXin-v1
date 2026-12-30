# tool-runtime 接线说明（P5 / T5 / T6 / T7）

## P5：插件工具 → 统一注册表 → agent-engine

`plugin_tool.mbt` 已提供可消费的生产接线点：

```moonbit
let proc = @plugin-system.boot_plugin(group, manifest, data_dir, config, services~)
let count = @tool-runtime.register_plugin_process(registry, proc)
// 与 web-console.capabilities.registered_of_tool 同样把 Tool 映射成
// @agent-engine.RegisteredTool（engine_risk_of(tool.risk())），
// handler 走 @tool-runtime.execute_gated(registry, gate, name, args, workspace)。
// 卸载时：unregister_plugin_tool_names(registry, proc.manifest().id(), plugin_tool_specs(proc))
```

工具名统一 `plugin.<plugin_id>.<tool>`，与内置 / MCP 工具同表；插件声明的 `risk`
经 `risk_of_plugin_risk` 映射，未知值按 `Dangerous` 处理。

## T5：按 token 截断

执行结果统一走 `@agent-engine.truncate_tool_result(result, max_tokens~)`，
返回 `(Json, Bool)`，截断对象带 `truncated` / `original_chars` / `original_tokens` / `preview`。
`truncate_json(value, max_chars)` 保留为兼容包装（折算 `chars / 4` token）。

## T6：MCP SSE 传输

`mcp_sse.mbt` 实现 MCP 2024-11-05 旧版 SSE 传输：
`McpSseClient::connect(sse_url)` → 读 `event: endpoint` → POST 请求到回传地址 →
从 SSE 流按 `id` 取 `event: message` 响应；`initialize` / `list_tools` / `call_tool` /
`register_mcp_sse_tools` 与 Streamable HTTP 客户端对齐。

`parse_mcp_servers` 已识别 `transport: "sse"`。生产接线处（`web-console/mcp_panel.mbt`
与 `web-console/capabilities.mbt`）按 `transport` 分支增加：

```moonbit
"sse" => {
  let client = @tool-runtime.McpSseClient::connect(server.url, headers~=server.headers)
  ignore(@tool-runtime.register_mcp_sse_tools(registry, client, server.name))
}
```

## T7：`execute` 签名对齐

新增 spec 对齐入口：

```moonbit
pub async fn execute_gated(
  registry : ToolRegistry,
  gate : @agent-engine.ApprovalGate,
  tool_name : String,
  args : Json,
  workspace : String,
  max_result_tokens~ : Int32 = 8_000,
  timeout_ms~ : Int32 = 30_000,
  audit? : AuditSink,
) -> Json raise ToolError
```

流程：`查工具 → 审批门判定（Allow 放行；NeedsApproval / Deny 均拒绝）→ 沙箱校验
（Sandbox::new(workspace) + 参数路径 realpath 校验）→ 执行（超时）→ 按 token 截断 → 审计`。

旧 `execute(registry, tool_name, args, approve, ...)` 保持向后兼容（web-console 现行调用点不改也能编译），
并支持可选 `gate=` / `workspace=` 标签参数渐进迁移；建议把
`web-console/capabilities.mbt:registered_of_tool` 的 `approve` 换成 `execute_gated` 与真实 `ApprovalGate`。
