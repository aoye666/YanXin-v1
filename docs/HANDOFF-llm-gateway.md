# llm-gateway 模块交接（V1）

> spec：`../../SPEC-llm-gateway.md` · 计划：`tasks/plan-llm-gateway.md` · 账本：`tasks/todo-llm-gateway.md`

## 结论

`llm-gateway` 的 13 个任务中 **10 个已完成**，3 个部分完成（见偏差）。
全仓 56 个测试通过，`moon check` / `moon fmt --check` 干净。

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

## 已知偏差（必须记录）

1. **`/v1/chat/completions` 的网关级端到端测试未通过**。
   `@http.get` 连本进程内 `@socket.TcpServer` 时，server 的 `accept` 一直等到测试超时，
   连接未建立。同样的模式在 `openai_test.mbt` 里（client 连假上游）是通的，
   所以问题在「同一 event loop 内 server + client」这一组合。
   当前用 `classify_path` 纯函数 + 响应体构造测试覆盖，**缺少真实 HTTP 往返证据**。
   待查：`@http.Server` 与 `@http.get` 在同一 task group 内的调度行为。

2. **SIGTERM 不是优雅退出**。`yanxin serve` / `yanxin gateway` 收到 SIGTERM 后
   进程以 143（128+15）退出，`gateway_stop` / `serve_stop` 未打印。
   `@signal.set_global_cancellation_signals` 调用了但未生效——
   可能需要在 event loop 启动后设置，或该 API 在 native 下行为不同。待查。

3. **`/v1/embeddings` 返回 501**。`embed` 适配器方法尚未实现（spec 成功标准 8 未满足）。

4. **重试/并发/限流未实现**。当前只有单次调用 + 超时；
   `max_attempts` / `max_concurrency` / 令牌桶只在配置里存在，执行层未接线。

5. **key 查找是空实现**。`handle_request` 的 `key_lookup` 在 `gateway.mbt` 里是
   `fn(_ref) { "" }`，即所有 provider 都用空 key。接入 vault 后才能真实调用上游。

6. **provider 的 `models` 字段未参与路由**。别名候选里的 `model` 直接透传，
   没有校验它是否在 provider 的 `models` 列表里。

## 下一模块入口

`agent-engine`：需要
- `llm-gateway` 的 `chat_with_route` / `chat_with_route_stream` 作为模型调用面；
- `foundation/storage` 的会话表；
- `foundation/ipc` 的请求/事件；
- 上表的 5 条偏差建议在 agent-engine 之前先修（尤其 1、2、5）。
