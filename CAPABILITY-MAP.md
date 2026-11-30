# Capability Map: 研心 / 研志 V1

> 批准日期：2026-11-25
> 产品定位：研心是 MoonBit 原生、Agent-first 的开源基底；研志是跑在研心上的官方 Agent。

## 模块表

| Module id | 仓库 | 职责 | 依赖 |
|---|---|---|---|
| `foundation` | yanxin | 主进程、进程管理、配置、日志、存储、密钥、审计、基础安全、IPC | — |
| `llm-gateway` | yanxin | Provider、模型、路由、流式、工具调用、embedding、用量观测 | foundation |
| `agent-engine` | yanxin | Agent 生命周期、会话、任务、上下文、计划/审批、模式 | foundation |
| `memory` | yanxin | 内置记忆引擎、可插拔后端、群记忆、迁移导入 | foundation, llm-gateway |
| `plugin-system` | yanxin | manifest、sidecar 进程、JSON-RPC、权限、热插拔、SDK | foundation |
| `tool-runtime` | yanxin | 内置工具、MCP 客户端、PTY 终端、sandbox | foundation, plugin-system |
| `scheduler` | yanxin | cron / 间隔 / 一次性任务、窗口、持久化 | foundation |
| `channel-gateway` | yanxin | Milky / QQ 官方 / OneBot 11 适配、账号、路由 | foundation, agent-engine |
| `web-console` | yanxin | REST / SSE / WebSocket、工作台、配置模式、初始化向导 | foundation, agent-engine, llm-gateway, memory, plugin-system, tool-runtime, channel-gateway |
| `ops-distribution` | yanxin | 安装器、Docker、systemd、更新、跨平台打包、CI | foundation, web-console |
| `yanzhi-plugins` | yanzhi | 世界、陪伴、群聊增强、媒体、研心预设插件 | agent-engine, memory, scheduler, plugin-system |
| `yanzhi-agent` | yanzhi | 官方研志 Agent 包：四模式、插件组合、世界模板、初始化骨架 | yanzhi-plugins, web-console, channel-gateway |

## 构建顺序

`foundation` → `llm-gateway` / `agent-engine`（可并行）→ `memory` / `plugin-system` / `scheduler` → `tool-runtime` / `channel-gateway` → `web-console` → `yanzhi-plugins` → `yanzhi-agent` → `ops-distribution`

## 边界约束

- `yanxin` 基底不依赖 `yanzhi` 的任何代码；`yanzhi` 通过研心发布的 SDK / 插件协议依赖基底。
- 群聊记忆归 `memory`；群聊触发和群管归 `yanzhi-plugins`，不互相混。
- 世界是 `yanzhi-plugins`，不进 `foundation`。
- Web 控制台拆工作台和配置模式，但归一个 `web-console` 模块，避免两个前端重复。
- 所有模块的 spec 名：`SPEC-<module-id>.md`，与本文件同目录。
