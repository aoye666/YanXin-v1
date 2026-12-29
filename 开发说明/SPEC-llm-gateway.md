# Spec: llm-gateway — V1

> Module id: `llm-gateway`
> Repository: `yanxin`
> Status: draft
> 依据：`CAPABILITY-MAP.md`、`SPEC-foundation.md`

## Objective

为研心提供一个**本地 AI 网关**：统一管理模型 provider、模型别名与路由、调用治理（重试/超时/限流/并发），对外暴露 OpenAI 兼容 HTTP 接口，对内暴露进程内 API 给 core 与插件使用。网关是**模型访问的唯一入口**——core、插件、Agent 都不持有上游 Key。

不做的事：不做金额计费、不做充值、不做用户配额、不做多租户账户体系。

### 用户故事

- 作为用户，我在配置模式里填一个 provider 和 key，就能让 Agent 用上模型，不需要改代码。
- 作为插件作者，我调 `llm.chat()` 就能用模型，不必知道上游是哪家、Key 在哪里。
- 作为运维者，我能看到每个 Agent / 任务 / 模型用了多少 token、失败率多少、延迟多少。
- 作为用户，我在本地其他程序里也能用这个网关（OpenAI 兼容），方便复用同一份 Key。

## Tech Stack

- MoonBit native（沿用 `foundation` 的构建与测试基线）
- HTTP 客户端与服务端：`moonbitlang/async/http`
- 配置：`foundation/config`（YAML → JSON → schema）
- 存储：`foundation/storage`（SQLite；usage 表）
- 密钥：`foundation/secrets`（vault 读取 provider key）
- IPC：`foundation/ipc`（供 core / console 调用）

## Commands

```bash
moon build --target native --release
moon check
moon test
moon fmt --check

# 单独起网关（开发/本地复用）
./target/native/release/build/cmd/yanxin/yanxin serve --data-dir ~/.yanxin

# 冒烟：OpenAI 兼容接口
curl -s http://127.0.0.1:38100/v1/models
curl -s http://127.0.0.1:38100/v1/chat/completions \
  -H 'content-type: application/json' \
  -d '{"model":"default","messages":[{"role":"user","content":"hi"}]}'
```

## Project Structure

```text
yanxin/llm-gateway/
├── provider/         # provider 定义、OpenAI 兼容适配、密钥引用
├── routing/          # 模型别名、优先级、回退
├── client/           # 统一 chat / embed 调用、流式、工具调用
├── usage/            # token 与请求统计（SQLite）
├── http/             # OpenAI 兼容 HTTP 层（/v1/models、/v1/chat/completions、/v1/embeddings）
├── service.mbt       # 进程内服务入口（供 core / 插件 / IPC 调用）
└── config.mbt        # provider / 路由 / 治理配置的 schema 与加载
```

## Code Style

- provider 适配器实现统一 trait，不在调用方写 `if provider == ...`。
- 所有对外调用返回结构化错误（`code` + `message` + 可重试标记），不抛裸字符串。
- 流式输出统一为 chunk 序列；非流式是流式的聚合，两条路径共用同一适配器。
- 敏感值（key、完整 prompt）不进入日志；日志走 `foundation/log` 的脱敏。

示例：

```moonbit
///|
pub(all) enum LlmError {
  Auth(message~ : String)
  RateLimit(message~ : String, retry_after_ms~ : Int)
  Upstream(message~ : String, status~ : Int, retryable~ : Bool)
  NoAdapter(model~ : String)
  Timeout(message~ : String)
}

///|
pub async fn chat(request : ChatRequest) -> ChatResult raise LlmError {
  let route = resolve_route(request.model) catch {
    _ => raise LlmError::NoAdapter(model=request.model)
  }
  for attempt in 0..<route.max_attempts {
    let outcome = try {
      Some(call_provider(route, request))
    } catch {
      error => {
        if !should_retry(error) || attempt + 1 == route.max_attempts {
          raise error
        }
        None
      }
    }
    match outcome {
      Some(result) => return result
      None => @async.sleep(backoff_ms(attempt))
    }
  }
  raise LlmError::Upstream(message="重试耗尽", status=0, retryable=false)
}
```

## Testing Strategy

- 单元测试：路由解析、回退顺序、重试判定、token 估算、usage 聚合、错误分类。
- 适配器测试：用本地假 HTTP server 模拟 OpenAI 兼容响应（含流式 SSE、工具调用、错误码）。
- HTTP 层测试：起真实网关（随机端口），验证 `/v1/models`、`/v1/chat/completions` 的请求/响应形状与鉴权。
- 治理测试：超时、限流、并发上限、重试退避（用注入的时钟/睡眠替代真实等待）。
- 不访问外网；所有上游由假 server 提供。
- 目标：核心路径行覆盖 ≥ 80%。

## Boundaries

- **Always：**
  - 上游 Key 只从 vault 读取，不写进配置明文
  - 每次调用记录 usage（模型、输入/输出 token、耗时、状态）
  - 错误分类稳定，调用方可据此决定是否重试
- **Ask first：**
  - 新增 provider 类型（非 OpenAI 兼容）
  - 改变 OpenAI 兼容接口的响应形状
  - 引入新的外部依赖
- **Never：**
  - 在日志里打印 Key、完整 prompt、完整响应
  - 做金额计费/充值/配额
  - 让插件绕过网关直连上游
  - 在网关里写 Agent / 记忆 / 渠道业务

## Success Criteria

1. 配置里加一个 provider（base_url + key 引用 + 模型列表）后，`/v1/models` 能列出其模型。
2. `POST /v1/chat/completions` 支持非流式与流式（SSE），响应形状与 OpenAI 一致。
3. 支持工具调用（tools / tool_calls）透传，且流式分片能正确聚合。
4. 模型别名可指向多个 provider/model，按优先级与回退顺序尝试；全部失败返回明确错误。
5. 重试仅对可重试错误生效（429 / 5xx / 网络），指数退避，最多 N 次；不可重试错误立即失败。
6. 超时、并发上限、每 provider 限流生效，超出返回结构化错误。
7. 每次调用写入 usage 表；可按 Agent / 任务 / 模型 / 时间查询 token 与请求数。
8. `POST /v1/embeddings` 可用，返回 OpenAI 兼容形状。
9. 上游 Key 不出现在配置、日志、HTTP 响应中；vault 缺失时给出可读错误。
10. 网关默认只监听 `127.0.0.1`；外部访问需显式配置。
11. 假上游 server 的全套集成测试通过；本地 P95 额外开销 < 20ms（不含上游耗时）。

## Out of Scope (Deferred)

- 金额计费、充值、账单、预算提醒
- 多租户 / 多用户账户
- 非 OpenAI 兼容 provider（Anthropic 原生、Gemini 原生）
- 模型自动发现与自动切换（按质量/价格择优）
- 语义缓存、prompt 缓存
- 音频/视频模型接口
- 分布式部署与多实例共享 usage

## Decisions (2026-11-26，按倾向定稿)

1. **网关进程形态**：与 core 同一个二进制、不同子命令（`yanxin gateway`）。理由：减少分发体积与部署单元；网关与 core 共享 foundation 的配置/密钥/存储。
2. **默认端口**：`config.yml` 的 `gateway.port` 优先，缺省 `38100`。默认只监听 `127.0.0.1`。
3. **usage 表内容**：只存模型、输入/输出 token、耗时、状态、Agent/任务标识；**不存 prompt 与响应正文**。理由：避免把对话内容复制进统计库，降低泄漏面。

以上三条按倾向执行；若要改动，按 delta spec 处理。
