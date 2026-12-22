# Spec: tool-runtime — V1

> Module id: `tool-runtime`
> Repository: `yanxin`
> Status: draft
> 依据：`CAPABILITY-MAP.md`、`SPEC-foundation.md`、`SPEC-agent-engine.md`、`SPEC-plugin-system.md`
> 上游决策：Q94（MCP 放基底）、事项十七（PTY 终端）

## Objective

为研心提供**工具的三层生态**：内置工具 + MCP 客户端 + 插件工具。
核心只负责「注册 / 查找 / 执行 / 沙箱 / 审批」，具体工具由内置实现、MCP Server 或插件提供。

不实现世界、渠道、记忆的具体业务（各有归模块），只提供**工具执行的统一入口**。

### 用户故事

- 作为用户，我能让 Agent 读文件、跑命令、搜代码，不需要自己写工具。
- 作为用户，我能接一个 MCP Server（如 filesystem / github），Agent 立刻多一批工具。
- 作为插件作者，我注册的工具和内置工具在同一个注册表里，Agent 无感。
- 作为运维者，危险工具（shell / 写文件 / 出网）必须过审批门，且限制在工作区内。

## Tech Stack

- MoonBit native
- 进程/终端：`foundation/process`（spawn + PTY）
- 文件：`moonbitlang/async/fs`
- HTTP：`moonbitlang/async/http`
- 审批：`agent-engine` 的 `ApprovalGate` / `Risk`
- 插件：`plugin-system` 的 `tool/call` RPC

## Project Structure

```text
yanxin/tool-runtime/
├── tool.mbt          # Tool 定义 + 参数 schema
├── registry.mbt      # 工具注册表
├── builtin/
│   ├── fs.mbt        # 读/写/列目录/搜索
│   ├── shell.mbt     # 一次性命令（非 PTY）
│   ├── terminal.mbt  # PTY 交互式终端会话
│   ├── http.mbt      # HTTP 请求
│   ├── memory.mbt    # 记忆读写（委托 memory）
│   └── schedule.mbt  # 定时任务（委托 scheduler）
├── mcp.mbt           # MCP 客户端（stdio）
├── mcp_http.mbt      # MCP Streamable HTTP 客户端
├── mcp_config.mbt    # config.yml 的 mcp.servers 解析
├── sandbox.mbt       # 路径围栏 + 工作区限制
└── executor.mbt      # 统一执行入口（审批 → 沙箱 → 执行 → 截断）
```

## 工具模型

```moonbit
pub struct Tool {
  name : String
  description : String
  parameters : Json      // JSON Schema
  risk : Risk           // Read / Write / Dangerous
  handler : (Json) -> Json
}
```

## 内置工具

| 工具 | 风险 | 说明 |
| --- | --- | --- |
| `read_file(path)` | Read | 读文本文件 |
| `write_file(path, content)` | Write | 写文本文件（工作区内） |
| `list_dir(path)` | Read | 列目录 |
| `search(pattern, path?, glob?)` | Read | 内容搜索 |
| `shell(cmd, cwd?, timeout_ms?)` | Dangerous | 一次性命令 |
| `terminal_spawn(cmd)` | Dangerous | 起 PTY 会话 |
| `terminal_write(id, data)` | Dangerous | 写终端 |
| `terminal_read(id)` | Read | 读终端输出 |
| `http_get(url, headers?)` | Dangerous | 出网 |
| `memory_recall(query, limit?)` | Read | 记忆召回 |
| `memory_write(kind, content, importance?)` | Write | 记忆写回 |
| `schedule_add(name, kind, spec, payload?)` | Write | 定时任务 |

## 沙箱

- **路径围栏**：所有文件工具只能访问 `workspace` 下的路径（`realpath` 校验，防 `../` 逃逸）。
- **命令白名单**（可选）：配置里可限制允许的命令前缀。
- **超时**：所有工具都有 `timeout_ms`（默认 30s），超时返回错误。
- **输出截断**：工具结果超过 `max_tokens` 时截断（复用 `agent-engine` 的 `truncate_tool_result`）。

## MCP 客户端

支持三种传输：

| 传输 | 说明 |
| --- | --- |
| `stdio` | spawn MCP Server 子进程，JSON-RPC over stdio |
| `sse` | Server-Sent Events（旧版） |
| `streamable_http` | Streamable HTTP（新版） |

- `list_tools()`：拉取 Server 的工具列表，注册进注册表（名字前缀 `mcp.<server>.<tool>`）。
- `call_tool(name, args)`：转发调用。

## 统一执行入口

```moonbit
pub async fn execute(
  registry : ToolRegistry,
  gate : ApprovalGate,
  tool_name : String,
  args : Json,
  workspace : String,
) -> Json
```

流程：`查工具 → 审批门判定 → 沙箱校验 → 执行 → 截断 → 审计`。

## Boundaries

- **Always：**
  - 文件工具必须过路径围栏（`realpath` 校验）
  - 危险工具必须过审批门
  - 所有工具都有超时
  - 工具结果超限截断
  - 执行进审计日志
- **Ask first：**
  - 新增内置工具
  - 改变沙箱规则（尤其是路径围栏）
  - 改变 MCP 传输
- **Never：**
  - 在 `tool-runtime` 里写世界/渠道/记忆的具体业务
  - 让工具绕过审批门
  - 在日志里打印完整工具结果

## Testing Strategy

- 单元：路径围栏（`..` / 绝对路径 / 符号链接）、审批门、超时、截断。
- 集成：内置工具（临时目录）、shell 执行、PTY 会话。
- 控制台接线：`web-console.build_builtin_tools` 以 `agent_workspace(data_dir)` 为沙箱根
  调用 `register_fs_tools / register_shell_tools / register_http_tools`，
  再把 `@tool-runtime.Risk` 映射成 `@agent-engine.Risk` 合并进对话工具表。
- MCP：假 MCP Server（stdio）跑通 `list_tools` + `call_tool`。
- 不访问外网（HTTP 用假 server）。

## Success Criteria

1. 工具注册表：注册 / 查找 / 列表。
2. 文件工具只能访问工作区，`../` 逃逸被拒绝。
3. 危险工具未过审批门时拒绝执行。
4. 所有工具有超时，超时返回结构化错误。
5. 工具结果超限截断。
6. PTY 终端可创建 / 读写 / 终止会话。
7. MCP stdio 能拉取工具并调用。
8. 插件工具与内置工具在同一注册表，Agent 无感。

## Out of Scope (Deferred)

- Wasm 沙箱（第二版）
- 图形化工具编排（`web-console`）
- 浏览器自动化 / 图像生成（Q102 明确不做）
