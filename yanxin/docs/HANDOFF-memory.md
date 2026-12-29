# memory 模块交接（V1）

> spec：`../../../开发说明/SPEC-memory.md` · 计划：`tasks/plan-memory.md` · 账本：`tasks/todo-memory.md`
> 最后更新：2026-11-27

## 结论

`memory` 的 14 个任务全部完成（Phase 1–4）。全仓 110 个测试通过，
`moon check` 0 errors。

## 已验证（有证据）

| 项 | 证据 |
| --- | --- |
| 五张表 + FTS5 迁移 | `memory_test.mbt`「迁移」 |
| 桶隔离 | `memory_test.mbt`「桶：同 scope 复用、不同群隔离」 |
| 记忆 CRUD | `memory_test.mbt`「记忆 CRUD」 |
| FTS 中文子串召回 | `recall_test.mbt`「召回：FTS 中文子串匹配」 |
| 短查询降级 LIKE | `recall_test.mbt`「召回：短查询降级 LIKE」 |
| 私聊/群隔离 | `recall_test.mbt`「召回：私聊内容不出现在群里」 |
| 按重要度重排 | `recall_test.mbt`「召回：按重要度重排」 |
| 预算裁剪 | `recall_test.mbt`「召回：预算裁剪与 limit 生效」 |
| 余弦相似度 | `recall_test.mbt`「余弦相似度」×2 |
| 四类句式抽取 | `write_back_test.mbt` ×5 |
| 去重合并 | `write_back_test.mbt`「写回：重复消息被去重合并」 |
| 衰减 + 下限 | `lifecycle_test.mbt`「衰减」 |
| 硬删 + FTS 不可召回 | `lifecycle_test.mbt`「硬删」 |
| trait 闭环 | `provider_test.mbt`「provider：默认实现走 trait 闭环」 |
| ReMe 导入（两种形状） | `provider_test.mbt`「ReMe 导入」×3 |

## 关键实现决策

1. **FTS5 需要显式启用**：项目 vendored 的 `sqlite3.c` amalgamation 里 FTS5 受
   `#ifdef SQLITE_ENABLE_FTS5` 保护，而 MoonBit 的 `native-stub` 不支持 `-D`。
   解法：新增 `foundation/storage/sqlite3_fts5.c` 薄包装单元，在 include 之前 `#define`。
2. **trigram 分词器**：默认分词器把连续中文当一个 token，`MATCH '研心'` 匹配不到
   「研心是一个 Agent 基底」。trigram 支持任意子串匹配，代价是索引更大、查询词需 ≥ 3 字符。
3. **`RecallScene` 用 `Direct` / `GroupChat`**：避免与 `Visibility` 的 `Private` / `Group`
   同名（MoonBit 的构造器可以同名，但 match 易混）。

## 已知偏差

1. hash embedding 语义弱（只保证相同文本相同向量），真实模型通过 provider 替换。
2. 去重是近似（余弦 > 0.9），宁可漏合并不要误合并。
3. 写回规则保守，复杂表述抽不到。
4. `memory_imports` 不参与去重，重复导入会重复写入。
5. `decay_importance` 是全量扫描（个人服务规模可接受）。

## 下一模块入口

`plugin-system`：需要
- 插件 manifest 的 `permissions` 里声明 `memory.read` / `memory.write`；
- `MemoryBackend` 作为插件注册点（插件实现自己的 backend）。

`agent-engine`：`recall` 的返回值可直接转成 `Message`（system 角色）注入 `ContextInput.memory`。
