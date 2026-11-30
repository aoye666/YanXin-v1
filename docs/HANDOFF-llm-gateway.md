# llm-gateway 模块交接（V1）

> spec：`../../SPEC-llm-gateway.md` · 计划：`tasks/plan-llm-gateway.md` · 账本：`tasks/todo-llm-gateway.md`
> 最后更新：2026-11-30

## 结论

`llm-gateway` 的 13 个任务**全部完成**（仅剩「人类 review」待用户确认）。
`moon check` 0 errors，本包 31 个测试通过，全仓 227 个测试通过。

2026-11-30 补齐的三项：

| 能力 | 位置 | 证据 |
| --- | --- | --- |
| `/v1/embeddings` 真实转发 | `embeddings.mbt` + `http.mbt` | `embeddings_test.mbt`「真实 HTTP 往返」 |
| 请求体构造 / 解析 | `embeddings.mbt` | `embeddings_test.mbt`「请求体构造与解析」 |
| 可重试错误重试 | `retry.mbt`（`chat_with_retry`） | 全仓测试 + `routing_test.mbt` 退避 |
| 模型别名校验（未知 → 400） | `retry.mbt`（`has_model_alias`）+ `http.mbt` | `embeddings_test.mbt`「重试与模型别名判定」 |
| provider 密钥解析 | `cmd/yanxin/gateway.mbt`（`lookup_key`） | 读 `YANXIN_KEY_<REF>` / `YANXIN_KEY` |

## 历史结论（2026-11-27，10/13 阶段）已被上表覆盖

## 已验证（有证据）

| 项 | 证据 |
| --- | --- |
| 配置解析与校验 | `config_test.mbt`（4 例，含拒绝明文密钥） |
| 错误分类与可重试判定 | `provider_test.mbt` |
| token 估算与 usage 读取 | `provider_test.mbt` |
| 别名解析与退避 | `routing_test.mbt` |
| SSE 行/正文解析、流式聚合、工具调用聚合 | `client_test.mbt`（4 例） |
| 非流式 chat 真实 HTTP 路径 | `openai_test.mbt`（假上游 server，200 + usage） |
| 401 映射为 AUTH | `openai_test.mbt` |
| 流式 chat 真实 HTTP 路径 | `openai_test.mbt`（SSE 2 分片 → 「你好」） |
| 路由回退与 provider 查找 | `governance_test.mbt` |
| usage 写入与聚合 | `usage_test.mbt`（count/input/output + WHERE 过滤） |
| 模型列表 / chat 响应体 / SSE 输出 / 路径分发 | `http_test.mbt`（5 例） |
| `yanxin gateway` 子命令 | 手工实测：`curl /v1/models` 返回别名与上游模型 |

## 手工实测记录

```text
$ yanxin init --data-dir /tmp/gw
$ cat /tmp/gw/config.yml   # llm.providers + llm.models + gateway.port
$ yanxin gateway --data-dir /tmp/gw &
$ curl -s http://127.0.0.1:38201/v1/models
{"object":"list","data":[{"id":"default",...},{"id":"m",...,"owned_by":"local"}]}
```

## 已知偏差（2026-11-30 更新）

已解决（此前记录）：

1. ~~`/v1/chat/completions` 网关级端到端测试未通过~~ → B1 已修，`openai_test.mbt` 有真实 HTTP 往返。
2. ~~SIGTERM 不优雅退出~~ → B2 已修（`defer` 清理 + 信号归一），`serve_stop` / `gateway_stop` 正常打印。
3. ~~`/v1/embeddings` 返回 501~~ → 已实现真实转发（`embeddings.mbt`）。
4. ~~重试未实现~~ → `chat_with_retry` 按 `LlmError::retryable` + `backoff_ms` 重试；
   **并发限流（`max_concurrency` 令牌桶）仍未接线**，当前只做超时与重试。
5. ~~key 查找是空实现~~ → `lookup_key` 读 `YANXIN_KEY_<REF>` / `YANXIN_KEY`；
   **vault 读取未接线**（vault 需解锁密码，属启动阶段决策）。
6. ~~provider 的 `models` 未参与路由~~ → 端点层校验别名（`has_model_alias`），
   未知别名返回 400 `unknown_model`；候选 model 是否在 provider.models 列表内的**严格校验仍未做**。

仍存在：

1. **并发限流未实现**：`max_concurrency` 仅在配置里，无令牌桶。
2. **vault 密钥读取未接线**：只从环境变量取。
3. **provider.models 严格校验未做**：别名候选可直接指向未声明模型。
4. **人类 review 未完成**（账本最后一项）。

## 下一模块入口

`agent-engine`：需要
- `llm-gateway` 的 `chat_with_route` / `chat_with_route_stream` / `embeddings_with_route` 作为模型调用面；
- `foundation/storage` 的会话表；
- `foundation/ipc` 的请求/事件；
