# Plan: agent-engine — V1

> Spec: `../../../开发说明/SPEC-agent-engine.md` · 账本：`tasks/todo-agent-engine.md`
> 依赖：`foundation`（storage / ipc / log / audit）、`llm-gateway`（ChatRequest / ChatResult / chat_with_route）

## 目标与边界

把「一条输入 → 组装上下文 → 调模型 → 执行工具 → 落库」这条 Agent 循环做成可持久化、可回放、可审批的模块。
**不做**渠道协议、记忆存储、插件加载、Web UI（各有归属模块）。

## 阶段划分

### Phase 1：数据模型与迁移

| 任务 | 内容 | 验收 | 规模 |
| --- | --- | --- | --- |
| Task 01 | SQLite 迁移：`agents` / `sessions` / `messages` / `tasks` / `task_runs` / `compressions` 六张表 | 空库迁移到最新；重复幂等；外键与索引齐全 | M |
| Task 02 | 消息模型 `Message`（role / content / tool_calls / tool_results / tokens）与 JSON 序列化 | 往返序列化无损；未知 role 报明确错误 | S |
| Task 03 | 会话 `Session`：创建 / 追加消息 / `seq` 单调 / 按窗口读回 | 重开数据库后 `seq` 连续；并发追加不重号 | M |
| Task 04 | Agent 定义与加载：`agents/<id>/` 目录、人格三件套路径、模式绑定 | 缺人格文件给明确错误；加载后可列出模式 | M |

**Checkpoint**：`moon test agent-engine` 全绿；迁移可从空库建到最新。

### Phase 2：模式与上下文治理

| 任务 | 内容 | 验收 | 规模 |
| --- | --- | --- | --- |
| Task 05 | 模式 `Mode`：四模板（companion / work / group / world），各带提示、工具权限、记忆可见性 | 四模式可切换；同一 Agent 共享人格与记忆 | M |
| Task 06 | 上下文组装（纯函数）：固定注入 + 滑动窗口 + 预算 | 给定预算产出确定的消息数组；表驱动测试 | M |
| Task 07 | 工具结果截断与大内容引用 | 超限结果被截断并标注；图片只留引用 | S |
| Task 08 | 摘要压缩 + 可回滚记录（`compressions` 表） | 压缩写记录；回滚后原消息可恢复；并发安全 | L |

**Checkpoint**：超预算会话能自动压缩并继续；压缩记录可查、可回滚。

### Phase 3：任务、审批与循环

| 任务 | 内容 | 验收 | 规模 |
| --- | --- | --- | --- |
| Task 09 | 任务 `Task` 状态机与运行记录 | 全状态转移有测试；非法转移报错 | M |
| Task 10 | 审批门 `ApprovalGate`：`/plan` `/approval` `/deny` `/normal` | 四态语义正确；危险操作进审计 | M |
| Task 11 | Agent 循环 `loop.mbt`：组装 → 调模型 → 执行工具 → 落库 | 假上游下跑通「输入 → 模型 → 工具 → 输出」 | L |
| Task 12 | 流式输出与取消 | 流式 chunk 有序；取消后落库为 `cancelled` | M |

**Checkpoint**：假上游下完整循环通过；取消不留脏状态。

### Phase 4：集成与硬化

| 任务 | 内容 | 验收 | 规模 |
| --- | --- | --- | --- |
| Task 13 | 假模型/假工具集成夹具 | 重复运行 10 次不 flake | M |
| Task 14 | 性能与安全：上下文组装基准、日志脱敏、审计完整性 | 基准记录；日志无 prompt 正文 | S |
| Task 15 | 文档与交接 | `docs/agent-engine.md` + `HANDOFF-agent-engine.md` | S |

**Checkpoint**：spec 的 8 条 Success Criteria 全部满足。

## 风险与缓解

| 风险 | 缓解 |
| --- | --- |
| 上下文组装的 token 估算不准（`estimate_tokens` 是近似） | 预算留 20% 余量；真实 usage 回写后校正 |
| 压缩与并发追加冲突 | 压缩在事务里做，`from_seq`/`to_seq` 快照；回滚按快照恢复 |
| 审批门与工具执行耦合过深 | 审批门只做「是否放行」的纯判定，执行由 loop 负责 |
| 流式取消留下半条助手消息 | 取消时把已聚合内容以 `cancelled` 落库，不丢失 |

## 与其它模块的契约

- 对 `channel-gateway`：暴露 `AgentLoop::handle(input) -> Reply`（同步语义），流式另开。
- 对 `memory`：上下文组装接受「记忆 provider」注入，不直接读记忆库。
- 对 `plugin-system`：压缩策略 / 注入器 / 重排器通过 trait 注入。
- 对 `web-console`：会话 / 任务 / 压缩记录只读查询接口。
