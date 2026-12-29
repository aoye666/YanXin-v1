# memory 模块说明（V1）

> 对应 spec：`../../../开发说明/SPEC-memory.md`；计划：`tasks/plan-memory.md`；账本：`tasks/todo-memory.md`。

## 已实现

| 能力 | 位置 | 状态 |
| --- | --- | --- |
| 五张表 + FTS5 迁移 | `memory/schema.mbt` | ✅ 含 trigram 分词器（中文子串匹配） |
| 记忆桶 | `memory/bucket.mbt` | ✅ agent / group / world 三 scope |
| 记忆 CRUD | `memory/store.mbt` | ✅ 写入即建索引、软删保留审计 |
| 召回 | `memory/recall.mbt` | ✅ FTS + 降级 LIKE + 可见性 + 重排 + 预算 |
| 向量 | `memory/embedding.mbt` | ✅ 确定性 hash embedding + 余弦 |
| 写回 | `memory/write_back.mbt` | ✅ 四类句式抽取（保守） |
| 生命周期 | `memory/lifecycle.mbt` | ✅ 去重合并、重要度衰减、硬删 |
| 可插拔后端 | `memory/provider.mbt` | ✅ `MemoryBackend` trait + SQLite 默认实现 |
| ReMe 导入 | `memory/import_reme.mbt` | ✅ 数组/对象两种形状，幂等记录 |

## 两层记忆模型

### Agent 级统一记忆

**一个 Agent = 一个人格 + 一套连续记忆**。渠道和模式只是入口，不是记忆边界：
世界里聊过的，私聊能想起来。

### 群级独立记忆空间

每个群一个 `Group` 桶，三层（群档案 / 成员档案 / 群内事件），**不跨群合并**。

## 数据模型

```text
memory_buckets(id, agent_id, scope, scope_id, created_at)
memories(id, bucket_id, kind, content, source, source_ref, importance, visibility, created_at, updated_at, deleted_at)
memories_fts(content, memory_id)        -- FTS5, tokenize='trigram'
memory_embeddings(memory_id, model, dim, vector)
memory_imports(id, source, imported_at, count, note)
```

- `kind`：`fact` / `preference` / `event` / `relationship` / `profile`
- `visibility`：`private` / `group` / `world`

## 可见性矩阵

| 场景 \ 可见性 | private | group | world |
| --- | --- | --- | --- |
| 私聊 / 世界（`Direct`） | ✅ | ❌ | ✅ |
| 群聊（`GroupChat`） | ❌ | ✅（本群桶） | ❌ |

私聊内容**不会**主动出现在群里；群聊内容也不会跨群（桶已经隔离）。

## 召回

1. **FTS5 `MATCH`**（查询 ≥ 3 字符，trigram 分词器）
2. **降级 `LIKE`**（短查询或 FTS 不可用）
3. **可见性过滤**（按 `RecallScene`）
4. **重排**：`importance/100 × 时间衰减(30 天半衰) × 相关度`
5. **预算裁剪**（`max_tokens`）

## 写回

规则抽取（**保守，宁可少记不要记错**）：

| 句式 | kind | importance |
| --- | --- | --- |
| 记住 / 别忘了 / 记一下 | fact | 90 |
| 我喜欢 / 我讨厌 / 我习惯 / 我偏好 | preference | 70 |
| 我叫 / 我的名字是 / 我是 / 叫我 | profile | 90 |
| 含昨天 / 今天 / 刚才且长度 > 10 | event | 40 |

写入前按 `hash_embedding` 余弦 > 0.9 去重合并。

## 可插拔后端

```moonbit
pub trait MemoryBackend {
  fn recall(self : Self, bucket, query, limit) -> Array[MemoryItem] raise MemoryError
  fn write(self : Self, bucket, kind, content, source, visibility, importance~) -> MemoryItem raise MemoryError
  fn forget(self : Self, id) -> Unit raise MemoryError
  fn list(self : Self, bucket_id, offset, limit) -> Array[MemoryItem] raise MemoryError
}
```

默认实现 `SqliteMemoryBackend`；ReMe / 向量库通过实现这个 trait 替换。

## 已知偏差

1. **hash embedding 语义弱**：确定性 hash 只保证「相同文本相同向量」，不表达语义相似；
   真实模型通过 provider 替换。
2. **FTS5 trigram 索引更大**：中文子串匹配的代价；个人服务规模可接受。
3. **去重是近似**：余弦 > 0.9 才合并，宁可漏合并不要误合并。
4. **写回规则保守**：只抽明确句式，复杂表述抽不到（需要 LLM 抽取作为后续增强）。
5. **`memory_imports` 不参与去重**：重复导入同一份数据会重复写入（调用方先清空）。
