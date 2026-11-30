# IPC 协议（foundation V1）

## 传输

- 传输层：**Unix domain socket**（Linux / macOS 首发）。
- 路径：由 `--data-dir` 派生，默认 `<data-dir>/run/yanxin.sock`。
- 帧格式：newline-delimited JSON（每条消息一行，UTF-8）。
- 单条上限：8 MiB（`MAX_MESSAGE_BYTES`）。超限由服务端回 `message too large` 并断开。
- 鉴权：V1 依赖文件系统权限；token 鉴权在 web-console 模块引入。
- 路径长度上限：由 `sockaddr_un.sun_path` 决定，单条 ≤ 107 字节，超长在 `unix_addr` 处直接报错。

> **实现说明（为什么需要 C 适配层）**
>
> `moonbitlang/async@0.22.5` 的 `@socket` 只暴露 IPv4 / IPv6 地址，没有 UDS 的公开 API；
> 而 `event_loop` / `fd_util` 都在 `internal/` 下，受 MoonBit internal 可见性规则限制
> 无法跨项目 import。
>
> 因此：`foundation/ipc/uds.c` 负责建 socket / bind / listen / accept / connect（返回裸 fd）；
> `foundation/ipc/uds.mbt` 把 fd 交给公开的 `@raw_fd.RawFdStream` 做异步读写，
> 仍然与 event loop 集成（不是阻塞 IO）。Windows 命名管道留给第二里程碑。
>
> 已知偏差：accept 是 5ms 轮询（`ACCEPT_POLL_MS`），不是事件驱动；个人服务连接频率低，
> 延迟无感，等 `moonbitlang/async` 公开 `event_loop` 后可去掉轮询。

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
