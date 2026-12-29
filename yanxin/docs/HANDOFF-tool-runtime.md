# tool-runtime 模块交接（V1）

> spec：`../../../开发说明/SPEC-tool-runtime.md` · 计划：`tasks/plan-tool-runtime.md` · 账本：`tasks/todo-tool-runtime.md`
> 最后更新：2026-11-30

## 结论

`tool-runtime` 的 14 个任务全部完成（Task 13 不 flake 见下），全仓测试通过、`moon check` 0 errors。
模块覆盖：工具模型 / 注册表 / 沙箱 / 内置工具（文件、shell、PTY、HTTP、记忆、定时）/ 统一执行入口 / MCP stdio / 插件工具集成。

## 已验证（有证据）

| 项 | 证据 |
| --- | --- |
| 注册 / 查找 / 重名 / 卸载 | `tool_test.mbt`「registry：注册 / 查找 / 重名 / 卸载」 |
| 路径围栏（相对路径） | `tool_test.mbt`「sandbox：工作区内的相对路径可解析」 |
| 路径围栏（`..` / 绝对路径） | `tool_test.mbt`「sandbox：.. 越界被拒绝」 |
| 未知工具拒绝 | `tool_test.mbt`「executor：未知工具报错」 |
| 审批拒绝不执行 | `tool_test.mbt`「executor：审批拒绝时不执行」 |
| 结果截断 | `tool_test.mbt`「executor：结果超限被截断」 |
| 文件工具读写 / 列表 / 搜索 / 越界 | `builtin_test.mbt`「内置文件工具：读写 / 列目录 / 搜索 / 越界拒绝」 |
| shell 执行与 stdout | `builtin_test.mbt`「内置 shell 工具：执行并捕获 stdout」 |
| memory 写入 / 召回 | `builtin_test.mbt`「委派工具：memory_write / memory_recall」 |
| schedule_add 落库 | `builtin_test.mbt`「委派工具：schedule_add 落库」 |
| MCP 握手 / list_tools / call_tool / 注册表 | `mcp_test.mbt`「mcp：stdio 握手 / list_tools / call_tool / 注册表集成」 |
| 插件工具元数据默认值 | `builtin_test.mbt`「plugin：PluginToolSpec 默认值」 |

## 关键实现决策

1. **`Risk` 独立定义**：`tool-runtime` 不 import `agent-engine`（避免与 `agent-engine` 的循环依赖），审批门由调用方用 `Approver` 回调注入。
2. **审计是同步旁路**：`AuditSink = (Json) -> Unit`；异步持久化（`foundation/audit`）由调用方缓冲，避免工具执行路径被审计 IO 阻塞。
3. **超时统一走 `@async.with_timeout_opt`**：所有内置工具默认 30s；超时返回结构化错误并记审计。
4. **`Tool::new` 的 `parameters` 是标签参数**（`parameters=...`）；匿名 async handler 必须写 `async fn(args) { ... }`。
5. **MCP 用 `@proc.write_to_process` / `read_from_process` 管道**：请求串行、按行 JSON；测试用 node 假 Server 验证。
6. **`builtin` 不再拆子包**：本模块文件全部放 `tool-runtime/` 根目录，避免子包 `moon.pkg` 与类型导入成本。

## 已知偏差

1. MCP 只实现 stdio（SSE / Streamable HTTP 未实现）。
2. MCP 请求串行，不处理服务端主动通知。
3. 插件工具需要调用方传入 `PluginToolSpec`（插件协议暂无 `tool/list`）。
4. shell 走 `/bin/sh -c`，不做命令白名单；靠 Dangerous + 审批门兜底。
5. `terminal_read` 非阻塞、单次最多 4KB。

## 下一模块入口

`channel-gateway`：工具侧已就绪（发消息工具可在后续接入 `channel-gateway` 的 `send`），MCP 客户端可直接复用。
