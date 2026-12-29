# agent-engine 模块说明（V1）

> 对应 spec：`../../../开发说明/SPEC-agent-engine.md`；计划：`tasks/plan-agent-engine.md`；账本：`tasks/todo-agent-engine.md`。

## 已实现

| 能力 | 位置 | 状态 |
| --- | --- | --- |
| 六张表迁移 | `agent-engine/schema.mbt` | ✅ agents / sessions / messages / tasks / task_runs / compressions |
| 消息模型 | `agent-engine/message.mbt` | ✅ 四角色、tool_calls/tool_results、JSON 往返 |
| 会话 | `agent-engine/session.mbt` | ✅ open 幂等、append 的 seq 单调、tail 按窗口 |
| Agent | `agent-engine/agent.mbt` | ✅ 人格三件套（AGENTS/SOUL/USER.md）、加载、读写 |
| 四模式 | `agent-engine/mode.mbt` | ✅ companion / work / group / world |
| 上下文治理 | `agent-engine/context.mbt` | ✅ 固定注入 + 滑动窗口 + 预算、工具结果截断、附件引用 |
| 压缩 | `agent-engine/compress.mbt` | ✅ 记录 / 列出 / 回滚（保留审计） |
| 任务 | `agent-engine/task.mbt` | ✅ 六态状态机、运行记录 |
| 审批门 | `agent-engine/approval.mbt` | ✅ 四模式 × 三风险纯判定、命令解析 |
| Agent 循环 | `agent-engine/loop.mbt` | ✅ 非流式 + 流式、工具调用、落库 |

## 数据模型

```text
agents(id, name, persona_dir, created_at, updated_at)
sessions(id, agent_id, channel, peer_id, mode, created_at, updated_at)
messages(id, session_id, seq, role, content, tool_calls_json, tool_results_json, tokens, created_at)
tasks(id, agent_id, session_id, title, state, workspace, created_at, updated_at)
task_runs(id, task_id, attempt, started_at, finished_at, exit_code, summary)
compressions(id, session_id, from_seq, to_seq, summary, tokens_before, tokens_after, created_at, reverted_at)
```

- `messages(session_id, seq)` 唯一索引：同一会话内 `seq` 不重号。
- `compressions.reverted_at` 非空表示已回滚（**不删除**，保留审计）。

## 四模式

| 模式 | 权限 | 记忆 | 触发 |
| --- | --- | --- | --- |
| `companion` | read-write | agent-level | 每条消息 |
| `work` | read-write | agent-level | 每条消息 |
| `group` | read-only | all（群记忆） | 被 @ 或命中关键词 |
| `world` | read-only | agent-level | 世界事件驱动 |

模式**不是独立 Agent**：同一 Agent 下共享人格与 Agent 级记忆，只裁剪行为与能力边界。

## 上下文治理

组装顺序（`assemble`）：

1. 人格三件套（`AGENTS.md` / `SOUL.md` / `USER.md` → system 消息）
2. 模式提示（system）
3. 相关记忆（system）
4. 历史消息（**从最新往回填**，预算不足时丢弃最旧的）

固定注入（1–3）不受预算裁剪——人格与模式是 Agent 之所以是它自己的前提。

工具结果超过 `max_tokens` 时截断为 `{truncated, original_chars, preview}`；
图片等大内容走 `attachment_ref`，只留路径与字节数。

## 审批门

| 模式 \ 风险 | Read | Write | Dangerous |
| --- | --- | --- | --- |
| `normal` | allow | allow | needs-approval |
| `plan` | allow | needs-approval（先给计划） | needs-approval |
| `approval` | allow | needs-approval | needs-approval |
| `deny` | allow | deny | deny |

审批门是**纯判定**，不执行操作；被拒绝的工具调用会作为一条 `tool` 消息写回，
模型能看到拒绝原因。

## Agent 循环

```moonbit
let reply = @agent-engine.run_once(
  db, gateway, key_lookup, agent, session, mode, gate, tools, "你好",
  @agent-engine.LoopConfig::new("default"),
)
```

流程：落用户消息 → 组装上下文 → 调模型 → 有 `tool_calls` 就逐个过审批门、执行、
把结果写回 → 无工具调用时返回。

流式版本 `run_stream(..., on_chunk)`：每收到一个 SSE 分片就回调，聚合后只落一条助手消息。

## 已知偏差

1. **流式不支持工具调用**：多轮往返在流式语义下不清晰；上游返回 `tool_calls` 只计数不执行。
2. **压缩只落记录，不自动重写会话**：`Compression::record` 记录区间与摘要，
   摘要写回会话由调用方（`memory` / `web-console`）负责。
3. **上下文预算的 token 估算近似**：复用 `llm-gateway.estimate_tokens`（按字符 / 4，中文上浮），
   真实 usage 回写后未做校正。
4. **`task_runs` 只记录起止，不含产物**：产物（文件等）由 `tool-runtime` 的工作区约定承载。
