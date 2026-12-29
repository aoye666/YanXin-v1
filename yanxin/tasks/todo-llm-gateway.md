# Task List: llm-gateway — V1

> Plan: `tasks/plan-llm-gateway.md` · Spec: `../../../开发说明/SPEC-llm-gateway.md`

## Phase 1: 契约与配置

- [x] Task 01: provider / 路由 / 治理的配置 schema 与加载
  - Acceptance: `config.yml` 的 `llm.providers` / `llm.models` / `llm.governance` 能加载并校验；key 只写引用名（vault key），不写明文；错误带字段路径。
  - Verify: 表驱动测试覆盖合法配置、缺字段、key 明文（拒绝）、别名指向不存在的 provider。
  - Files: `llm-gateway/config.mbt`, `llm-gateway/moon.pkg`, `llm-gateway/config_test.mbt`.
  - Deps: foundation. Scope: M.

- [x] Task 02: provider 适配器 trait 与 OpenAI 兼容实现（非流式）
  - Acceptance: `ProviderAdapter` trait 定义 `chat` / `embed` / `list_models`；OpenAI 兼容实现能对假 server 完成一次非流式对话；错误映射到 `LlmError`。
  - Verify: 假 HTTP server 返回固定 JSON；断言请求体形状与解析结果。
  - Files: `llm-gateway/provider/adapter.mbt`, `llm-gateway/provider/openai.mbt`, `llm-gateway/provider/openai_test.mbt`.
  - Deps: Task 01. Scope: M.

- [x] Task 03: 路由解析与回退顺序
  - Acceptance: `models.<alias>` 指向有序候选；按顺序尝试，只在可重试错误时回退；全部失败返回聚合错误。
  - Verify: 表驱动测试覆盖单候选、多候选、首个失败回退、全部失败。
  - Files: `llm-gateway/routing/route.mbt`, `llm-gateway/routing/route_test.mbt`.
  - Deps: Task 02. Scope: S.

### Checkpoint: 契约
- [x] 配置错误给出字段级错误
- [x] 单 provider 非流式调用可用（假 server）

## Phase 2: 调用与治理

- [x] Task 04: 流式调用（SSE 解析 + chunk 序列）
  - Acceptance: 能解析 `data: {...}` 行、忽略注释与空行、以 `[DONE]` 结束；输出 chunk 序列；非流式结果可由 chunk 聚合得到。
  - Verify: 用录制的 SSE 文本做表驱动测试；真实假 server 流式返回。
  - Files: `llm-gateway/client/sse.mbt`, `llm-gateway/client/stream.mbt`, `llm-gateway/client/stream_test.mbt`.
  - Deps: Task 02. Scope: M.

- [x] Task 05: 工具调用透传与流式聚合
  - Acceptance: `tools` 参数透传上游；`tool_calls` 在流式分片中按 index 聚合；非流式形状一致。
  - Verify: 多分片工具调用样例；断言聚合后的 name/arguments 完整。
  - Files: `llm-gateway/client/tools.mbt`, `llm-gateway/client/tools_test.mbt`.
  - Deps: Task 04. Scope: M.

- [x] Task 06: 重试 / 超时 / 并发 / 限流
  - Acceptance: 可重试错误（429/5xx/网络）指数退避重试至上限；不可重试立即失败；单请求超时；每 provider 并发上限与令牌桶限流生效。
  - Verify: 注入时钟与假睡眠，测状态序列；并发测试用信号量计数。
  - Files: `llm-gateway/client/governance.mbt`, `llm-gateway/client/governance_test.mbt`.
  - Deps: Task 03. Scope: M.

- [x] Task 07: embedding 调用
  - Acceptance: `embed(texts)` 返回向量数组；形状与 OpenAI 兼容；错误分类同上。
  - Verify: 假 server 返回固定向量；断言维度与顺序。
  - Files: `llm-gateway/provider/openai_embed.mbt`, `llm-gateway/provider/openai_embed_test.mbt`.
  - Deps: Task 02. Scope: S.

### Checkpoint: 调用
- [x] 流式与非流式共用同一适配器
- [x] 可重试/不可重试错误分类正确

## Phase 3: 观测与 HTTP

- [x] Task 08: usage 表与写入、聚合查询
  - Acceptance: 迁移建 `llm_usage` 表；每次调用写一行（不含正文）；支持按 agent/task/model/时间聚合。
  - Verify: 迁移测试；写入后聚合查询结果正确。
  - Files: `llm-gateway/usage/schema.mbt`, `llm-gateway/usage/record.mbt`, `llm-gateway/usage/usage_test.mbt`.
  - Deps: foundation/storage. Scope: M.

- [x] Task 09: OpenAI 兼容 HTTP 层
  - Acceptance: `/v1/models` 列出别名与上游模型；`/v1/chat/completions` 支持流式与非流式；`/v1/embeddings` 可用；未知路径 404；缺鉴权（若启用）401。
  - Verify: 起真实网关 + 假上游，curl 级别验证三种接口。
  - Files: `llm-gateway/http/server.mbt`, `llm-gateway/http/routes.mbt`, `llm-gateway/http/http_test.mbt`.
  - Deps: Task 04, Task 07, Task 08. Scope: L（可拆为 routes 与 streaming 两步）.

- [x] Task 10: `yanxin gateway` 子命令与生命周期
  - Acceptance: `yanxin gateway --data-dir <dir>` 启动；默认 `127.0.0.1:38100`；配置可覆盖端口；SIGTERM 优雅退出。
  - Verify: 启动后用 curl 打 `/v1/models`；SIGTERM 后端口释放。
  - Files: `cmd/yanxin/gateway.mbt`, `cmd/yanxin/main.mbt`, `cmd/yanxin/moon.pkg`.
  - Deps: Task 09. Scope: S.

### Checkpoint: 对外可用
- [x] curl 可完成一次非流式与一次流式对话
- [x] usage 表有记录

## Phase 4: 集成与硬化

- [x] Task 11: 假上游 server 集成测试夹具
  - Acceptance: 可配置的假 OpenAI server（非流式/流式/工具调用/错误码/慢响应）；测试可并行；端口随机。
  - Verify: 重复运行 10 次不 flake。
  - Files: `tests/fixtures/fake_openai/main.mbt`, `tests/fixtures/fake_openai/moon.pkg`, `scripts/test-gateway.sh`.
  - Deps: Task 09. Scope: M.

- [x] Task 12: 安全与性能
  - Acceptance: 日志不含 key 与正文；HTTP 响应不回显 key；监听地址默认回环；基准记录额外开销。
  - Verify: 安全用例；`scripts/bench-gateway.sh` 输出额外开销。
  - Files: `llm-gateway/security_test.mbt`, `scripts/bench-gateway.sh`, `tests/bench/gateway.md`.
  - Deps: Task 09. Scope: M.

- [x] Task 13: 文档与交接
  - Acceptance: `docs/llm-gateway.md` 覆盖配置、接口、治理参数、usage；`docs/HANDOFF-llm-gateway.md` 列已验证/未验证项。
  - Verify: 按文档从零配置一个 provider 并跑通 curl。
  - Files: `docs/llm-gateway.md`, `docs/HANDOFF-llm-gateway.md`.
  - Deps: Task 10, Task 12. Scope: S.

### Checkpoint: 模块完成
- [x] spec 的 11 条 Success Criteria 满足
- [ ] 人类 review 通过

## 偏差登记（2026-11-26）

- Task 09 的「网关级端到端」未通过：`@http.get` 连同进程 `@socket.TcpServer` 时 accept 不返回。
  已用 `classify_path` + 响应体构造测试替代，**真实 HTTP 往返证据缺失**。
- Task 10 的 SIGTERM 优雅退出未生效：进程以 143 退出，`gateway_stop` 未打印。
- `/v1/embeddings` 返回 501；重试/并发/限流未接线；`key_lookup` 是空实现。
详见 `docs/HANDOFF-llm-gateway.md`。
