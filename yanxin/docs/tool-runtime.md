# tool-runtime 模块说明（V1）

> 对应 spec：`../../../开发说明/SPEC-tool-runtime.md`；计划：`tasks/plan-tool-runtime.md`；账本：`tasks/todo-tool-runtime.md`。

## 已实现

| 能力 | 位置 | 状态 |
| --- | --- | --- |
| `Tool` 模型 + 参数读取 | `tool.mbt` | ✅ 名字 / 描述 / JSON Schema / 风险 / async handler |
| 工具注册表 | `registry.mbt` | ✅ 注册 / 查找 / 列表 / 重名拒绝 / 卸载 |
| 路径围栏 | `sandbox.mbt` | ✅ `realpath` 校验，防 `../` 与符号链接逃逸 |
| 文件工具 | `fs.mbt` | ✅ `read_file` / `write_file` / `list_dir` / `search` |
| shell 工具 | `shell.mbt` | ✅ 一次性命令，带超时，捕获 stdout/stderr |
| PTY 终端工具 | `terminal.mbt` | ✅ `terminal_spawn` / `write` / `read` / `kill` |
| HTTP 工具 | `http.mbt` | ✅ `http_get`，带超时与可选 headers |
| 记忆 / 定时委托 | `memory.mbt` / `schedule.mbt` | ✅ `memory_recall` / `memory_write` / `schedule_add` |
| 统一执行入口 | `executor.mbt` | ✅ 查工具 → 审批 → 超时执行 → 截断 → 审计 |
| MCP stdio 客户端 | `mcp.mbt` | ✅ initialize / list_tools / call_tool / 注册进注册表 |
| 插件工具集成 | `plugin_tool.mbt` | ✅ 插件工具与内置工具同一注册表 |

## 工具清单

| 工具 | 风险 | 说明 |
| --- | --- | --- |
| `read_file(path)` | Read | 读文本文件（工作区内） |
| `write_file(path, content)` | Write | 写文本文件（工作区内） |
| `list_dir(path?)` | Read | 列目录（工作区内） |
| `search(pattern, path?)` | Read | 按文件名搜索（工作区内） |
| `shell(cmd, cwd?, timeout_ms?)` | Dangerous | 一次性命令，返回 `{exit_code, stdout, stderr}` |
| `terminal_spawn(cmd?)` | Dangerous | 起 PTY 会话，返回 `{id, pid}` |
| `terminal_write(id, data)` | Dangerous | 向 PTY 写 |
| `terminal_read(id)` | Read | 读 PTY 输出（最多 4KB） |
| `terminal_kill(id)` | Dangerous | 终止 PTY 会话 |
| `http_get(url, headers?, timeout_ms?)` | Dangerous | HTTP GET，返回 `{status, body}` |
| `memory_recall(query, limit?)` | Read | 记忆召回（委托 `memory`） |
| `memory_write(kind, content, importance?)` | Write | 记忆写回（委托 `memory`，自动去重） |
| `schedule_add(name, kind, spec, payload?)` | Write | 新增定时任务（委托 `scheduler`） |

MCP 工具注册名：`mcp.<server>.<tool>`；插件工具注册名：`plugin.<plugin_id>.<tool>`。

## 统一执行流程

```text
execute(registry, tool_name, args, approve, max_result_chars?, timeout_ms?, audit?)
  → 查工具（未知 → 审计 + ToolError）
  → approve(name, risk)（拒绝 → 审计 + permission_denied）
  → 执行（@async.with_timeout_opt，默认 30s）
  → truncate_json（默认 32k 字符）
  → audit({tool, risk, ok, truncated, duration_ms})
```

- 审批回调由调用方注入（`tool-runtime` 不依赖 `agent-engine`，避免循环依赖）。
- 审计回调是**同步**的旁路：回调失败不影响工具执行；生产环境把它接到 `foundation/audit` 的 append-only 日志。

## MCP 客户端

- 传输：stdio（`McpClient::connect(group, cmd, args)`），JSON-RPC 按行收发。
- 握手：`initialize` + `notifications/initialized`，协议版本 `2024-11-05`。
- `list_tools()` 返回原始工具数组；`register_mcp_tools(registry, client, server_name, risk?)` 批量注册。
- 生命周期绑定调用方的 `TaskGroup`；`close()` 关闭管道并取消子进程。

## 已知偏差

1. **MCP 只实现 stdio**：spec 列出的 SSE / Streamable HTTP 未实现，留作后续（当前主流 MCP Server 均支持 stdio）。
2. **MCP 请求为串行同步**：一次只发一个请求，不处理服务端主动通知（除跳过非匹配 id 外）。
3. **插件工具需要调用方提供元数据**：`PluginToolSpec` 由插件注册响应或 manifest 填充；插件协议目前没有 `tool/list` RPC，批量注册接口已就绪但未与 `plugin-system` 的启动流程自动接线。
4. **shell 工具用 `/bin/sh -c`**：符合「一次性命令」语义，但命令内容无法做参数级白名单；风险等级标记为 Dangerous，必须过审批门。
5. **terminal_read 非阻塞**：一次最多读 4KB，无输出时返回空串（不做等待）。
6. **审计为同步回调**：异步持久化需调用方自行缓冲（避免工具执行路径被审计 IO 阻塞）。
