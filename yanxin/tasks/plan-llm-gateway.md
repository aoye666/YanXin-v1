# Implementation Plan: llm-gateway — V1

Source spec: `../../../开发说明/SPEC-llm-gateway.md`

## Overview

在 `foundation` 之上实现本地 AI 网关：provider 与密钥引用、模型别名与路由回退、统一 chat/embed 调用（流式 + 工具调用）、调用治理（重试/超时/限流/并发）、token 用量统计，以及 OpenAI 兼容 HTTP 层。网关与 core 共用 `yanxin` 二进制，通过 `yanxin gateway` 子命令启动。

## Architecture Decisions

- **单二进制双模式**：`yanxin gateway --data-dir <dir>` 进入网关模式；与 core 共享配置、vault、SQLite。
- **适配器 trait**：`ProviderAdapter` 统一 `chat` / `chat_stream` / `embed` / `list_models`；OpenAI 兼容是首个实现，其它 provider 以后加。
- **路由即别名**：配置里 `models.<alias>` 指向一组 `{provider, model}`，按优先级尝试；回退只发生在可重试错误上。
- **治理在网关内部**：重试、超时、并发信号量、每 provider 令牌桶都在 `service.mbt` 一层，适配器保持纯粹。
- **usage 落 SQLite**：新表 `llm_usage`，字段 `id/at/agent_id/task_id/model/provider/input_tokens/output_tokens/duration_ms/status/error_code`；不存正文。
- **HTTP 层薄**：只做协议转换与鉴权（回环 + 可选 token），业务全在 service。
- **流式**：SSE 输出 `data: {chunk}\n\n`，以 `data: [DONE]` 结束；内部用 chunk 序列，聚合出非流式结果。

## Task List

### Phase 1: 契约与配置
- [x] Task 01: provider / 路由 / 治理的配置 schema 与加载
- [x] Task 02: provider 适配器 trait 与 OpenAI 兼容实现（非流式）
- [x] Task 03: 路由解析与回退顺序

### Checkpoint: 契约
- [ ] 配置错误给出字段级错误
- [ ] 单 provider 非流式调用可用（假 server）

### Phase 2: 调用与治理
- [x] Task 04: 流式调用（SSE 解析 + chunk 序列）
- [x] Task 05: 工具调用透传与流式聚合
- [x] Task 06: 重试 / 超时 / 并发 / 限流
- [x] Task 07: embedding 调用

### Checkpoint: 调用
- [ ] 流式与非流式共用同一适配器
- [ ] 可重试/不可重试错误分类正确

### Phase 3: 观测与 HTTP
- [x] Task 08: usage 表与写入、聚合查询
- [x] Task 09: OpenAI 兼容 HTTP 层（`/v1/models`、`/v1/chat/completions`、`/v1/embeddings`）
- [x] Task 10: `yanxin gateway` 子命令与生命周期

### Checkpoint: 对外可用
- [ ] curl 可完成一次非流式与一次流式对话
- [ ] usage 表有记录

### Phase 4: 集成与硬化
- [ ] Task 11: 假上游 server 集成测试夹具
- [ ] Task 12: 安全（key 不泄漏、监听地址、日志脱敏）与性能基准
- [ ] Task 13: 文档与交接

### Checkpoint: 模块完成
- [ ] spec 的 11 条 Success Criteria 满足
- [ ] 人类 review 通过

## Risks and Mitigations

| Risk | Impact | Mitigation |
|---|---|---|
| `moonbitlang/async/http` 的 SSE 支持不足 | 高 | Task 04 先做最小 SSE 解析冒烟；不足则用 `get_stream` 自己按行切 |
| 工具调用的流式分片聚合易错 | 高 | 用 OpenAI 真实分片样例做表驱动测试 |
| 并发/限流在 async 下难测 | 中 | 注入时钟与睡眠，测状态而非墙钟 |
| token 计数依赖上游 usage 字段 | 中 | 上游缺失时按字符估算并标记 `estimated` |
| 网关与 core 同二进制导致参数耦合 | 低 | 子命令各自解析自己的参数，共享部分走 foundation |

## Open Questions

无。spec 的三个问题已定稿；实现中的变化按 delta spec 处理。
