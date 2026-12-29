# Spec: agent-engine — V1

> Module id: `agent-engine`
> Repository: `yanxin`
> Status: draft
> 依据：`CAPABILITY-MAP.md`、`SPEC-foundation.md`、`SPEC-llm-gateway.md`
> 上游决策：HANDOFF §2 的 13 条已批准决策（不重议）

## Objective

为研心提供 **Agent-first 的核心运行时**：Agent（人格 + 记忆 + 工具权限的载体）的生命周期、会话、任务、上下文治理、计划/审批与模式。

`agent-engine` 不实现渠道、记忆存储、插件加载与 Web UI；它只回答一件事：
**一个 Agent 收到一条输入后，如何组装上下文、调用模型、执行工具、产出结果，并把这整个过程可持久化、可回放、可审批地记录下来。**

### 用户故事

- 作为用户，我在 QQ 私聊里说一句话，Agent 能带着人格、记忆和最近对话回复我（而不是每次从零开始）。
- 作为用户，我让 Agent「把这个仓库的测试跑一遍并总结」，它能把这件事当**任务**执行：有工作区、有运行记录、有产物，中途我可以看进度、可以中断。
- 作为运维者，我能看到某个会话的 token 用量、压缩历史，必要时回滚到压缩前。
- 作为谨慎的用户，我能在 `/plan` 模式下先看计划再批准执行，对危险操作走 `/approval` 二次确认。
- 作为开发者，我不需要关心模型是哪个 provider，只用 `agent-engine` 的会话/任务 API。

## Tech Stack

- MoonBit native（沿用 `foundation` 的构建与测试基线）
- 存储：`foundation/storage`（SQLite；会话/消息/任务/压缩记录表）
- 模型调用：`llm-gateway` 的 `ChatRequest` / `ChatResult` / `chat_with_route(_stream)`
- 日志与审计：`foundation/log`、`foundation/audit`（危险操作与审批进审计）
- 进程内通信：`foundation/ipc`（UDS 已就绪）

## Project Structure

```text
yanxin/agent-engine/
├── agent.mbt          # Agent 定义、加载、生命周期
├── mode.mbt           # 模式：人格基底 + 提示 + 工具权限 + 记忆可见性 + 触发策略
├── session.mbt        # 会话：消息序列、持久化、恢复
├── message.mbt        # 消息模型（role / content / tool_calls / tool_results）
├── task.mbt           # 任务：状态机、运行记录、产物
├── context.mbt        # 上下文治理：预算、滑动窗口、截断
├── compress.mbt       # 自动摘要压缩 + 可回滚记录
├── approval.mbt       # 计划/审批：/plan /approval /deny /normal
├── loop.mbt           # Agent 循环：组装上下文 → 调模型 → 执行工具 → 落库
└── schema.mbt         # 迁移（agents / sessions / messages / tasks / task_runs / compressions）
```

## Code Style

- 状态机显式建模（`enum` + 转移函数），不靠散落的 Bool。
- 所有落库写入走事务；一次 Agent 循环要么完整提交，要么回滚。
- 上下文组装是纯函数（输入：Agent + 模式 + 记忆 + 历史 + 预算；输出：消息数组），便于单测。
- 危险操作（shell / 文件写 / 网络）必须经过审批门，且进审计日志。
- 不直接 `println`，走 `foundation/log`。

## 数据模型

```text
agents(id, name, persona_dir, created_at, updated_at)
sessions(id, agent_id, channel, peer_id, mode, created_at, updated_at)
messages(id, session_id, seq, role, content, tool_calls_json, tool_results_json, tokens, created_at)
tasks(id, agent_id, session_id, title, state, workspace, created_at, updated_at)
task_runs(id, task_id, attempt, started_at, finished_at, exit_code, summary)
compressions(id, session_id, from_seq, to_seq, summary, tokens_before, tokens_after, created_at, reverted_at)
```

- `sessions.mode`：`companion` / `work` / `group` / `world`（四模式）。
- `tasks.state`：`pending` / `running` / `paused` / `done` / `failed` / `cancelled`。
- `compressions.reverted_at`：非空表示该次压缩已被回滚（保留审计）。

## 上下文治理（Q95 已批准）

1. **固定注入**：人格三件套（`AGENTS.md` / `SOUL.md` / `USER.md`）+ 当前模式提示 + 用户画像 + 相关记忆。
2. **最近对话**：按 token 预算滑动窗口。
3. **超长自动压缩**：旧对话摘要写回 `compressions` 并保留来源；可手动触发、可查看、可回滚。
4. **工具结果截断**：超过 `tool_result_max_tokens` 的结果被截断并标注 `[truncated]`。
5. **大内容走附件引用**：图片等不进上下文正文，只留引用。
6. **插件接管点**：压缩策略 / 上下文注入器 / 重排器可被插件覆盖（通过 trait 注入，不锁死默认实现）。

## 模式（Q98 / 事项十六）

模式 = **人格基底 + 行为提示 + 工具权限 + 记忆可见性 + 触发策略** 的组合，**不是独立 Agent**。

内置四模板：`companion`（陪伴）、`work`（工作）、`group`（群聊）、`world`（世界）。
同一 Agent 下多个模式共享同一个人格与 Agent 级记忆；模式只裁剪行为与能力边界。

## Boundaries

- **Always：**
  - 每次模型调用写 usage（经 `llm-gateway`）
  - 危险工具调用经过审批门并进审计
  - 会话恢复后能接着上次继续（`seq` 单调）
  - 压缩必须可回滚
- **Ask first：**
  - 改变消息表 schema（迁移策略）
  - 改变审批门语义（`normal` / `plan` / `approval` / `deny`）
  - 引入新的模式
- **Never：**
  - 在 `agent-engine` 里写渠道协议（QQ / Milky / OneBot）
  - 在 `agent-engine` 里写记忆存储实现（归 `memory` 模块）
  - 在 `agent-engine` 里写插件加载（归 `plugin-system`）
  - 把完整 prompt / 工具结果正文写进日志

## Testing Strategy

- 单元测试：上下文组装（预算/窗口/截断）、压缩与回滚、状态机转移、审批门语义。
- 会话持久化：临时 SQLite，写入 → 重开 → 恢复，`seq` 连续。
- 任务：创建 → running → done / failed / cancelled；运行记录与产物。
- 假模型：用 `llm-gateway` 的假上游（已有 `openai_test.mbt` 模式），不访问外网。
- 目标：核心路径行覆盖 ≥ 80%。

## Success Criteria

1. 创建 Agent → 开会话 → 发消息 → 落库 → 重开进程能恢复，`seq` 连续无空洞。
2. 上下文按 token 预算组装：超预算时滑动窗口 + 摘要压缩，压缩记录可查、可回滚。
3. 工具结果超限被截断并标注；图片等大内容只留附件引用。
4. 四模式各自有独立提示与工具权限；同一 Agent 下共享人格与记忆。
5. `/plan` 模式下先给出计划、等批准；`/approval` 对危险操作二次确认；`/deny` 拒绝；`/normal` 恢复。
6. 任务有完整状态机与运行记录；可中断、可恢复、可取消。
7. 危险操作全部进审计日志，日志中不含完整 prompt / 工具结果正文。
8. 假上游下 Agent 循环跑通：输入 → 模型 → 工具 → 输出。

## Out of Scope (Deferred)

- 真实渠道协议（`channel-gateway`）
- 记忆存储与检索实现（`memory`）
- 插件加载与 sidecar（`plugin-system`）
- Web 工作台与配置页（`web-console`）
- 多 Agent 协作 / 调度（未来）

## Open Questions

无阻塞项。实现中若出现需要用户裁决的语义（如「压缩后原消息是否保留」），按 delta spec 处理。
