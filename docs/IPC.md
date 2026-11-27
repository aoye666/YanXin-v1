# IPC 协议（foundation V1）

## 传输

- 传输层：TCP `127.0.0.1`，端口 `0` 由内核分配。
- 帧格式：newline-delimited JSON（每条消息一行，UTF-8）。
- 单条上限：8 MiB（`MAX_MESSAGE_BYTES`）。超限由服务端回 `message too large` 并断开。
- 鉴权：V1 依赖回环地址 + 文件系统权限；token 鉴权在 web-console 模块引入。

> 已知偏差：spec 写的是 Unix domain socket。`moonbitlang/async@0.22.5` 未公开 UDS API，
> 首版用 TCP 回环，端口由 `IpcServer::port()` 暴露。补 C 适配层后切 UDS，
> 客户端改为按 socket 文件路径连接。

## 消息形态

请求：

```json
{"jsonrpc":"2.0","id":7,"method":"agent.status","params":{}}
```

成功响应：

```json
{"jsonrpc":"2.0","id":7,"result":{"state":"running"}}
```

错误响应：

```json
{"jsonrpc":"2.0","id":7,"error":{"code":-32000,"message":"..."}}
```

事件（服务端 → 客户端，无 id）：

```json
{"jsonrpc":"2.0","event":"service.exited","data":{"name":"core","code":1}}
```

## 客户端行为

- `request(id, method, params, timeout_ms=5000)`：发一条请求，读响应；期间收到的事件被跳过。
  超时抛 `IpcError("IPC 请求超时")`。
- `next_event(timeout_ms=5000)`：读一条事件，跳过响应；超时返回 `None`。

## 服务端行为

- `serve_once(handler)`：接受一个连接，逐行处理请求直到断开。
- `serve_forever(handler)`：循环 `serve_once`。
- `broadcast(event, data)`：向所有已登记连接推送事件。

## 错误码

V1 只有两类：`-32000`（服务端处理错误）与 `invalid message`（解析失败）。
稳定错误码表在 `llm-gateway` / `agent-engine` 接入时统一补。
