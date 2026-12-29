# Spec: memory — V1

> Module id: `memory`
> Repository: `yanxin`
> Status: draft
> 依据：`CAPABILITY-MAP.md`、`SPEC-foundation.md`、`SPEC-llm-gateway.md`、`SPEC-agent-engine.md`
> 上游决策：Q13（核心内置 + 可插拔后端）、Q14（两层模型）、Q99（跨渠道身份）

## Objective

为研心提供**一等核心能力**的长期记忆：存储、召回、写回、生命周期管理，全部由核心自带
不依赖外部服务的默认实现；ReMe / 向量库 / 远程记忆服务只作为**可选 provider** 替换实现。

记忆不是「给上下文加个 RAG」，而是 Agent 之所以连续的东西：
**世界里聊过的，私聊能想起来；不同群之间不串味。**

### 用户故事

- 作为用户，我在私聊里提过的事，Agent 隔几天还能自然想起来（而不是每次从零）。
- 作为群友，Agent 记得这个群的氛围、每个群友的设定和梗，不会每次像新人。
- 作为运维者，我能浏览、搜索、删除某条记忆，也能看到它是从哪次对话来的。
- 作为迁移者，我能把现有 ReMe 的数据导入，而不是丢掉重来。
- 作为插件作者，我能实现一个记忆 provider 替换默认实现（但默认实现必须开箱可用）。

## Tech Stack

- MoonBit native
- 存储：`foundation/storage`（SQLite；FTS5 虚拟表 + 向量 BLOB）
- 检索：FTS5 全文 + embedding 余弦暴力（小规模，个人服务足够）
- 降级：FTS / 向量不可用时回退关键词匹配（`LIKE` + 分词）
- 迁移：ReMe 导出的 JSON / Markdown 文件

## 两层记忆模型（Q14 已批准）

### 1. Agent 级统一记忆

**一个 Agent = 一个人格 + 一套连续记忆**；渠道和模式只是入口，不是记忆边界。

- 每条记忆带来源标签：`private` / `group` / `world` / `console`
- 召回时在同一个记忆库里检索，再按**可见性**过滤
- 世界 ↔ 私聊完全共享；私聊内容**不能**主动出现在群里

### 2. 群级独立记忆空间

每个群独立，三层：

| 层 | 内容 | 例子 |
| --- | --- | --- |
| 群档案 | 群氛围、规矩、常用梗、话题偏好 | 「这个群喜欢用颜文字，深夜聊得多」 |
| 成员档案 | 每个群友的称呼、性格、关系、说过的事 | 「阿澈是群主，喜欢猫」 |
| 群内事件 | 群里最近发生了什么、谁和谁有什么关系 | 「上周五群主和阿澈吵架了」 |

群成员按「渠道 + 平台用户 ID」**群内建档、不跨群合并**（Q99）。

## 跨场景可见性

| 来源 \ 目标 | 私聊 | 本群 | 其他群 |
| --- | --- | --- | --- |
| 私聊 | ✅ | ❌ | ❌ |
| 世界 | ✅ | ❌ | ❌ |
| 本群 | ⚠️ 仅 owner 相关事实 | ✅ | ❌ |
| 其他群 | ❌ | ❌ | — |

## Project Structure

```text
yanxin/memory/
├── bucket.mbt        # 记忆桶：agent / group / world 的隔离与归属
├── store.mbt         # 记忆 CRUD（SQLite）
├── recall.mbt        # 召回：FTS + 向量 + 降级关键词 + 可见性过滤
├── write_back.mbt    # 写回：从对话里抽取值得记的事实
├── provider.mbt      # 可插拔后端 trait + 默认实现
├── import_reme.mbt   # ReMe 数据导入
├── lifecycle.mbt     # 生命周期：去重、合并、衰减、删除
└── schema.mbt        # 迁移
```

## 数据模型

```text
memory_buckets(id, agent_id, scope, scope_id, created_at)
  -- scope: agent | group | world；scope_id: 群号 / owner id / 空

memories(id, bucket_id, kind, content, source, importance, visibility, created_at, updated_at)
  -- kind: fact | preference | event | relationship | profile
  -- visibility: private | group | world

memories_fts(content, memory_id)  -- FTS5 虚拟表

memory_embeddings(memory_id, vector BLOB, model, dim)

memory_imports(id, source, imported_at, count, note)
```

## 召回策略

1. **查询改写**：把用户输入拆成关键词 / 实体。
2. **候选召回**：
   - FTS5 `MATCH`（主路径）
   - 向量余弦 Top-K（有 embedding 时）
   - 降级：`LIKE` + 分词（前两者都不可用时）
3. **可见性过滤**：按 `bucket` 与 `visibility` 过滤掉不该出现的内容。
4. **重排**：`importance × 时间衰减 × 相关度`。
5. **预算裁剪**：返回不超过 `max_tokens` 的条目。

## 写回策略

- 对话结束后，从「用户消息 + 助手回复」里抽取值得记的事实（规则 + 可选 LLM）。
- **去重**：内容相似度 > 阈值时合并（更新 `updated_at` 与 `importance`）。
- **重要度**：用户明确说的偏好 > 随口一提；`importance` 0–100。
- 写回失败不阻塞对话（记日志，下次重试）。

## 可插拔后端

```moonbit
pub trait MemoryBackend {
  recall(bucket, query, limit) -> Array[MemoryItem]
  write(bucket, item) -> MemoryId
  forget(id) -> Unit
  list(bucket, offset, limit) -> Array[MemoryItem]
}
```

- 默认实现：`SqliteMemoryBackend`（本模块，开箱可用）。
- 可选实现：ReMe provider / 向量库 provider / 远程服务 provider。
- 插件通过 `plugin-system` 的 manifest 声明 `memory.read` / `memory.write` 权限后注册。

## Boundaries

- **Always：**
  - 默认实现不依赖任何外部服务
  - 每条记忆可追溯到来源（会话 / 消息 / 导入批次）
  - 删除是软删除 + 可审计
  - 可见性过滤在**召回之后、注入之前**执行，不依赖调用方
- **Ask first：**
  - 改变记忆表 schema
  - 改变可见性规则
  - 引入新的 embedding 模型
- **Never：**
  - 把私聊内容注入到群聊上下文
  - 把完整对话正文复制进记忆（只存抽取后的事实）
  - 在 `memory` 里写渠道协议或 Agent 循环

## Testing Strategy

- 单元：桶隔离、可见性过滤、去重、衰减、召回排序。
- 集成：写入 → 召回 → 预算裁剪；跨库不串味。
- 迁移：ReMe 样例文件导入后条数与内容一致。
- 降级：关掉 FTS / 向量时仍能关键词召回。
- 不访问外网（embedding 用假实现）。

## Success Criteria

1. 默认实现开箱可用（不装任何外部服务），写入 → 召回闭环。
2. 两层记忆：Agent 级跨渠道连续；群级独立、不跨群串味。
3. 可见性规则：私聊内容不出现在群里；群内 owner 相关事实可进长期记忆。
4. 召回在 FTS 不可用时降级关键词，仍能返回结果。
5. 写回去重（相似内容合并）与重要度排序生效。
6. 记忆可浏览、搜索、软删除，且每条可追溯来源。
7. ReMe 数据可导入，条数与内容一致。
8. 可插拔后端 trait 可用，默认实现与 provider 实现可互换。

## Out of Scope (Deferred)

- 分布式向量库 / 大规模 ANN 索引（个人服务规模不需要）
- 多 Agent 共享记忆
- 记忆的自动遗忘策略调优（先给固定公式）
- Web 记忆浏览页（归 `web-console`）

## Open Questions

无阻塞项。embedding 模型的具体选型在实现时按「可替换」处理，默认用假实现（hash 向量）保证可测。
