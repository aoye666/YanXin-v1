# 开发说明

研心 / 研志 V1 的全部开发文档集中在这里。根目录 [README.md](../README.md) 是面向使用者的项目总览，这里面向想读设计、接手开发或核对 SPEC 完成情况的人。

## 阅读顺序

| 顺序 | 文档 | 用途 |
| --- | --- | --- |
| 1 | [CAPABILITY-MAP.md](CAPABILITY-MAP.md) | 12 个模块的职责边界、依赖关系与构建顺序（先读这个） |
| 2 | [SPEC-GAPS-20261222.md](SPEC-GAPS-20261222.md) | 当前实现与 13 份 SPEC 的逐条对齐结果、剩余缺口、验证记录（看现状） |
| 3 | [SPEC-*.md](SPEC-foundation.md) | 13 份模块规格，Success Criteria 是验收依据 |
| 4 | [HANDOFF.md](HANDOFF.md) | 交接记录、环境坑、MoonBit 语法坑（含历史阶段记录，时效以 SPEC-GAPS 为准） |
| 5 | [DECISION-PACK.md](DECISION-PACK.md) | 早期成本/风险/方案对比（历史决策材料） |

## 规格清单（13 份）

| 文件 | 模块 |
| --- | --- |
| `SPEC-foundation.md` | 主进程、配置、日志、存储、密钥、审计、IPC |
| `SPEC-llm-gateway.md` | Provider、路由、流式、限流、usage、embedding |
| `SPEC-agent-engine.md` | Agent 生命周期、会话、任务、上下文、策略 |
| `SPEC-memory.md` | 记忆引擎、可插拔后端、召回/写回/导入 |
| `SPEC-plugin-system.md` | manifest、sidecar、JSON-RPC、权限、热插拔 |
| `SPEC-tool-runtime.md` | 内置工具、MCP、PTY、超时与审计 |
| `SPEC-scheduler.md` | cron / 间隔 / 一次性任务、窗口、持久化 |
| `SPEC-channel-gateway.md` | Milky / QQ 官方 / OneBot 11 适配与路由 |
| `SPEC-web-console.md` | REST / SSE / WebSocket、工作台、认证、向导 |
| `SPEC-ops-distribution.md` | 安装器、systemd、Docker、打包、更新、CI |
| `SPEC-a2a.md` | Agent-to-Agent 协议与远端消息信任边界 |
| `SPEC-yanzhi-agent.md` | 研志官方 Agent 包：四模式、组装、boot |
| `SPEC-yanzhi-plugins.md` | 世界、陪伴、群聊、媒体、预设五组插件 |

## 其他位置

- `yanxin/docs/`：基底各包的模块级说明与交接记录（`HANDOFF-<module>.md`、`IPC.md` 等）。
- `yanxin/tasks/`：各模块的历史计划与任务账本。
- `yanxin/ops-distribution/docs/`：发行包安装与运维说明。
- `yanzhi/docs/`：研志侧交接文档。
