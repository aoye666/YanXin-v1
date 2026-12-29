# Task List: agent-engine — V1

> Plan: `tasks/plan-agent-engine.md` · Spec: `../../../开发说明/SPEC-agent-engine.md`

## Phase 1: 数据模型与迁移

  - [x] Task 01: SQLite 迁移（六张表）
  - Acceptance: `agents` / `sessions` / `messages` / `tasks` / `task_runs` / `compressions` 建表；外键、索引齐全；重复迁移幂等。
  - Verify: `moon test agent-engine`；空库迁移到最新；重复 apply 不重复执行。
  - Files: `agent-engine/schema.mbt`, `agent-engine/schema_test.mbt`.
  - Deps: foundation/storage. Scope: M.

  - [x] Task 02: 消息模型与 JSON 序列化
  - Acceptance: `Message` 含 role / content / tool_calls / tool_results / tokens；往返序列化无损；未知 role 报明确错误。
  - Verify: 表驱动测试（纯文本 / 工具调用 / 工具结果 / 混合）。
  - Files: `agent-engine/message.mbt`, `agent-engine/message_test.mbt`.
  - Deps: Task 01. Scope: S.

  - [x] Task 03: 会话与 `seq` 单调
  - Acceptance: 创建会话、追加消息、`seq` 单调不减且无空洞；重开数据库可恢复；按窗口读回。
  - Verify: 临时 SQLite；写入 → 重开 → 恢复；并发追加不重号。
  - Files: `agent-engine/session.mbt`, `agent-engine/session_test.mbt`.
  - Deps: Task 01. Scope: M.

  - [x] Task 04: Agent 定义与加载
  - Acceptance: `agents/<id>/` 目录 + 人格三件套路径；缺文件给明确错误；可列出可用模式。
  - Verify: 临时目录建 Agent；缺 `AGENTS.md` 报错；加载后列出四模式。
  - Files: `agent-engine/agent.mbt`, `agent-engine/agent_test.mbt`.
  - Deps: Task 01, Task 03. Scope: M.

### Checkpoint: 数据模型
- [ ] `moon test agent-engine` 全绿
- [ ] 迁移可从空库建到最新

## Phase 2: 模式与上下文治理

  - [x] Task 05: 四模式
  - Acceptance: companion / work / group / world 各有提示、工具权限、记忆可见性；同一 Agent 共享人格与记忆。
  - Verify: 四模式切换；权限差异断言。
  - Files: `agent-engine/mode.mbt`, `agent-engine/mode_test.mbt`.
  - Deps: Task 04. Scope: M.

  - [x] Task 06: 上下文组装纯函数
  - Acceptance: 固定注入 + 滑动窗口 + 预算；给定输入产出确定数组。
  - Verify: 表驱动（空历史 / 满预算 / 超预算 / 带工具结果）。
  - Files: `agent-engine/context.mbt`, `agent-engine/context_test.mbt`.
  - Deps: Task 05. Scope: M.

  - [x] Task 07: 工具结果截断与大内容引用
  - Acceptance: 超 `tool_result_max_tokens` 截断并标注；图片只留附件引用。
  - Verify: 边界测试（刚好 / 超一字节 / 超大）。
  - Files: `agent-engine/context.mbt`（截断部分）, `agent-engine/context_test.mbt`.
  - Deps: Task 06. Scope: S.

  - [x] Task 08: 摘要压缩与回滚
  - Acceptance: 压缩写 `compressions`；回滚后原消息可恢复；并发安全。
  - Verify: 压缩 → 回滚 → 内容一致；并发压缩不互相污染。
  - Files: `agent-engine/compress.mbt`, `agent-engine/compress_test.mbt`.
  - Deps: Task 03, Task 06. Scope: L.

### Checkpoint: 上下文
- [ ] 超预算会话自动压缩并继续
- [ ] 压缩记录可查、可回滚

## Phase 3: 任务、审批与循环

  - [x] Task 09: 任务状态机与运行记录
  - Acceptance: 状态机全覆盖；非法转移报错；运行记录含 attempt / 起止 / 退出码 / 摘要。
  - Verify: 全转移表驱动；非法转移断言。
  - Files: `agent-engine/task.mbt`, `agent-engine/task_test.mbt`.
  - Deps: Task 01. Scope: M.

  - [x] Task 10: 审批门
  - Acceptance: `/plan` `/approval` `/deny` `/normal` 四态语义正确；危险操作进审计。
  - Verify: 四态互转；审计记录存在。
  - Files: `agent-engine/approval.mbt`, `agent-engine/approval_test.mbt`.
  - Deps: Task 09. Scope: M.

  - [x] Task 11: Agent 循环
  - Acceptance: 组装 → 调模型 → 执行工具 → 落库；假上游下跑通。
  - Verify: 假上游 + 假工具；断言消息序列与 usage。
  - Files: `agent-engine/loop.mbt`, `agent-engine/loop_test.mbt`.
  - Deps: Task 06, Task 09, Task 10, llm-gateway. Scope: L.

  - [x] Task 12: 流式输出与取消
  - Acceptance: chunk 有序；取消后落库为 `cancelled`，不留半条消息。
  - Verify: 流式假上游；中途取消。
  - Files: `agent-engine/loop.mbt`, `agent-engine/loop_test.mbt`.
  - Deps: Task 11. Scope: M.

### Checkpoint: 循环
- [ ] 假上游下完整循环通过
- [ ] 取消不留脏状态

## Phase 4: 集成与硬化

  - [x] Task 13: 假模型/假工具集成夹具
  - Acceptance: 可配置延迟 / 错误 / 工具调用；重复运行 10 次不 flake。
  - Verify: `moon test agent-engine` 连续 10 次。
  - Files: `tests/fixtures/fake_agent/*`, `scripts/test-agent-engine.sh`.
  - Deps: Task 11. Scope: M.

  - [x] Task 14: 性能与安全
  - Acceptance: 上下文组装基准；日志无 prompt 正文；审计完整。
  - Verify: 基准脚本 + 安全用例。
  - Files: `agent-engine/security_test.mbt`, `tests/bench/agent-engine.md`.
  - Deps: Task 11. Scope: S.

  - [x] Task 15: 文档与交接
  - Acceptance: `docs/agent-engine.md` + `docs/HANDOFF-agent-engine.md` 覆盖设计、偏差、验证。
  - Verify: 按文档从零建 Agent 跑通。
  - Files: `docs/agent-engine.md`, `docs/HANDOFF-agent-engine.md`.
  - Deps: Task 14. Scope: S.

### Checkpoint: 模块完成
- [ ] spec 的 8 条 Success Criteria 满足
- [ ] 人类 review 通过
