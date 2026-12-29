# Plan: tool-runtime — V1

> Spec: `../../../开发说明/SPEC-tool-runtime.md` · 账本：`tasks/todo-tool-runtime.md`

## 目标与边界

统一工具入口：注册表 + 内置工具 + 沙箱 + 审批 + MCP。**不做**世界/渠道/记忆业务。

## 阶段划分

### Phase 1：工具模型与注册表

| 任务 | 内容 | 验收 | 规模 |
| --- | --- | --- | --- |
| Task 01 | `Tool` 定义 + 参数 schema | 参数校验 | S |
| Task 02 | 工具注册表 | 注册 / 查找 / 列表 / 重名拒绝 | S |

### Phase 2：沙箱与内置工具

| 任务 | 内容 | 验收 | 规模 |
| --- | --- | --- | --- |
| Task 03 | 路径围栏 | `../` / 绝对路径 / 符号链接逃逸被拒绝 | M |
| Task 04 | 文件工具（读/写/列目录/搜索） | 工作区内可用，区外拒绝 | M |
| Task 05 | shell 工具（一次性命令 + 超时） | 超时返回错误 | M |
| Task 06 | PTY 终端工具 | 创建/读写/终止 | M |
| Task 07 | HTTP 工具（假 server） | 请求/响应正确 | S |
| Task 08 | 记忆/定时委托工具 | 委托到 memory / scheduler | S |

### Phase 3：统一执行入口

| 任务 | 内容 | 验收 | 规模 |
| --- | --- | --- | --- |
| Task 09 | 审批门 + 沙箱 + 截断 | 危险工具未批准拒绝 | M |
| Task 10 | 审计日志 | 每次执行有记录 | S |

### Phase 4：MCP 与集成

| 任务 | 内容 | 验收 | 规模 |
| --- | --- | --- | --- |
| Task 11 | MCP stdio 客户端 | 假 MCP Server 跑通 list_tools + call_tool | L |
| Task 12 | 与 plugin-system 集成（插件工具） | 插件工具与内置同注册表 | M |
| Task 13 | 不 flake | 连续 10 次 | S |
| Task 14 | 文档与交接 | `docs/tool-runtime.md` + `HANDOFF-tool-runtime.md` | S |

## 风险与缓解

| 风险 | 缓解 |
| --- | --- |
| 路径围栏绕过（符号链接） | 用 `realpath` 而不是字符串前缀 |
| shell 注入 | 不做 shell 字符串拼接，参数化；白名单可选 |
| MCP 协议演进 | 同时支持 sse 与 streamable_http |
| 工具结果过大 | 统一截断 |
