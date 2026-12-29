# Task List: memory — V1

> Plan: `tasks/plan-memory.md` · Spec: `../../../开发说明/SPEC-memory.md`

## Phase 1: 桶与存储

  - [x] Task 01: 迁移（五张表 + FTS5）
  - Acceptance: `memory_buckets` / `memories` / `memories_fts` / `memory_embeddings` / `memory_imports`；FTS5 可用。
  - Verify: 空库迁移；`CREATE VIRTUAL TABLE ... USING fts5` 成功。
  - Files: `memory/schema.mbt`, `memory/schema_test.mbt`.
  - Deps: foundation/storage. Scope: M.

  - [x] Task 02: 记忆桶
  - Acceptance: `agent` / `group` / `world` 三 scope；`(agent_id, scope, scope_id)` 唯一；不同群隔离。
  - Verify: 同 scope 复用；跨群隔离断言。
  - Files: `memory/bucket.mbt`, `memory/bucket_test.mbt`.
  - Deps: Task 01. Scope: M.

  - [x] Task 03: 记忆 CRUD
  - Acceptance: 写入/读取/软删除/列表；软删后召回不可见但审计可查。
  - Verify: 往返无损；软删断言。
  - Files: `memory/store.mbt`, `memory/store_test.mbt`.
  - Deps: Task 02. Scope: M.

### Checkpoint: 桶与存储
- [ ] 写入 → 读取闭环；桶隔离通过

## Phase 2: 召回与可见性

  - [x] Task 04: FTS5 召回 + 降级关键词
  - Acceptance: FTS 可用走 MATCH；不可用回退 LIKE。
  - Verify: 两条路径各一组用例。
  - Files: `memory/recall.mbt`, `memory/recall_test.mbt`.
  - Deps: Task 03. Scope: M.

  - [x] Task 05: 向量召回（余弦暴力）+ 假 embedding
  - Acceptance: Top-K 正确；维度不匹配报错。
  - Verify: 确定性 hash 向量；边界用例。
  - Files: `memory/embedding.mbt`, `memory/embedding_test.mbt`.
  - Deps: Task 03. Scope: M.

  - [x] Task 06: 可见性过滤
  - Acceptance: 私聊内容不出现在群里；群内 owner 事实可进长期记忆。
  - Verify: 4×4 可见性矩阵表驱动。
  - Files: `memory/recall.mbt`, `memory/visibility_test.mbt`.
  - Deps: Task 04, Task 05. Scope: L.

  - [x] Task 07: 重排与预算裁剪
  - Acceptance: `importance × 时间衰减 × 相关度`；预算裁剪不超限。
  - Verify: 排序确定性；预算边界。
  - Files: `memory/recall.mbt`, `memory/recall_test.mbt`.
  - Deps: Task 06. Scope: M.

### Checkpoint: 召回
- [ ] 可见性矩阵通过；降级路径可用

## Phase 3: 写回与生命周期

  - [x] Task 08: 写回（规则抽取）
  - Acceptance: 常见句式能抽出事实；写回失败不阻塞。
  - Verify: 表驱动抽取用例。
  - Files: `memory/write_back.mbt`, `memory/write_back_test.mbt`.
  - Deps: Task 03. Scope: L.

  - [x] Task 09: 去重与合并
  - Acceptance: 相似内容合并；不同内容保留。
  - Verify: 阈值边界用例。
  - Files: `memory/lifecycle.mbt`, `memory/lifecycle_test.mbt`.
  - Deps: Task 08. Scope: M.

  - [x] Task 10: 生命周期（衰减/软删/审计）
  - Acceptance: 衰减公式确定；删除可追溯。
  - Verify: 时间推进断言；软删后审计可见。
  - Files: `memory/lifecycle.mbt`, `memory/lifecycle_test.mbt`.
  - Deps: Task 09. Scope: M.

### Checkpoint: 写回
- [ ] 写回 → 去重 → 召回闭环

## Phase 4: provider 与迁移

  - [x] Task 11: `MemoryBackend` trait + 默认实现
  - Acceptance: trait 可替换；默认实现开箱可用。
  - Verify: 默认实现与假 provider 互换。
  - Files: `memory/provider.mbt`, `memory/provider_test.mbt`.
  - Deps: Task 07, Task 10. Scope: M.

  - [x] Task 12: ReMe 导入
  - Acceptance: 样例导入条数与内容一致；重复导入幂等。
  - Verify: 样例文件；重复导入断言。
  - Files: `memory/import_reme.mbt`, `memory/import_reme_test.mbt`.
  - Deps: Task 11. Scope: M.

  - [x] Task 13: 集成与不 flake
  - Acceptance: 连续 10 次全绿。
  - Verify: 循环跑。
  - Files: `scripts/test-memory.sh`.
  - Deps: Task 12. Scope: S.

  - [x] Task 14: 文档与交接
  - Acceptance: `docs/memory.md` + `docs/HANDOFF-memory.md`.
  - Verify: 按文档从零跑通。
  - Files: `docs/memory.md`, `docs/HANDOFF-memory.md`.
  - Deps: Task 13. Scope: S.

### Checkpoint: 模块完成
- [ ] spec 的 8 条 Success Criteria 满足
