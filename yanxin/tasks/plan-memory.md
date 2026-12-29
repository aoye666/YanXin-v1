# Plan: memory — V1

> Spec: `../../../开发说明/SPEC-memory.md` · 账本：`tasks/todo-memory.md`

## 目标与边界

把「记忆」做成核心内置的一等能力：默认 SQLite 实现开箱可用，ReMe / 向量库作为可选 provider。
**不做**分布式向量库、多 Agent 共享、Web 记忆页（各有归属）。

## 阶段划分

### Phase 1：桶与存储

| 任务 | 内容 | 验收 | 规模 |
| --- | --- | --- | --- |
| Task 01 | 迁移：`memory_buckets` / `memories` / `memories_fts` / `memory_embeddings` / `memory_imports` | 空库迁移到最新；FTS5 可用 | M |
| Task 02 | 记忆桶：`agent` / `group` / `world` 三种 scope，按 `agent_id + scope + scope_id` 唯一 | 同 agent 同 scope 复用；不同群隔离 | M |
| Task 03 | 记忆 CRUD：写入 / 读取 / 软删除 / 列表 | 往返无损；软删除后召回不可见但审计可查 | M |

**Checkpoint**：写入 → 读取闭环；桶隔离断言通过。

### Phase 2：召回与可见性

| 任务 | 内容 | 验收 | 规模 |
| --- | --- | --- | --- |
| Task 04 | FTS5 召回 + 降级关键词 | FTS 可用走 MATCH；不可用回退 LIKE | M |
| Task 05 | 向量召回（余弦暴力）+ 假 embedding | Top-K 正确；维度不匹配报错 | M |
| Task 06 | 可见性过滤（私聊/群/世界矩阵） | 私聊内容不出现在群里；群内 owner 事实可进长期记忆 | L |
| Task 07 | 重排：`importance × 时间衰减 × 相关度` + 预算裁剪 | 排序确定；预算裁剪不超限 | M |

**Checkpoint**：召回结果符合可见性矩阵；降级路径可用。

### Phase 3：写回与生命周期

| 任务 | 内容 | 验收 | 规模 |
| --- | --- | --- | --- |
| Task 08 | 写回：规则抽取（偏好/事实/事件）+ 可选 LLM | 常见句式能抽出事实；写回失败不阻塞 | L |
| Task 09 | 去重与合并（相似度阈值） | 相似内容合并；不同内容保留 | M |
| Task 10 | 生命周期：衰减、软删除、审计 | 衰减公式确定；删除可追溯 | M |

**Checkpoint**：写回 → 去重 → 召回闭环。

### Phase 4：provider 与迁移

| 任务 | 内容 | 验收 | 规模 |
| --- | --- | --- | --- |
| Task 11 | `MemoryBackend` trait + 默认实现 | trait 可替换；默认实现开箱可用 | M |
| Task 12 | ReMe 导入（JSON / Markdown） | 样例导入条数与内容一致；重复导入幂等 | M |
| Task 13 | 集成与不 flake | 连续 10 次全绿 | S |
| Task 14 | 文档与交接 | `docs/memory.md` + `HANDOFF-memory.md` | S |

**Checkpoint**：spec 的 8 条 Success Criteria 全部满足。

## 风险与缓解

| 风险 | 缓解 |
| --- | --- |
| SQLite FTS5 在 native-stub 编译里缺失 | 先探测 `sqlite3_compileoption_used("ENABLE_FTS5")`；不可用则降级 LIKE |
| embedding 模型不可用 | 默认实现用「hash 向量」（确定性、零依赖），真实模型作为可选 provider |
| 去重阈值调参 | 先给固定阈值（0.9），留配置项 |
| 写回误抽 | 抽取规则保守（只抽明确句式），并保留 `source` 便于人工纠正 |

## 与其它模块的契约

- 对 `agent-engine`：`recall(bucket, query, budget)` 返回可直接注入 `ContextInput.memory` 的消息。
- 对 `plugin-system`：`MemoryBackend` 是注册点；权限 `memory.read` / `memory.write`。
- 对 `web-console`：`list` / `search` / `forget` 只读+软删接口。
