# foundation 集成测试（tests/integration）

需要真实 Unix domain socket / 文件系统的集成用例，按 spec 的
`tests/integration` 布局放在这里（包名 `aoye/yanxin/tests/integration`）。

用例：

1. `IPC 断线后自动重连`：起两个前后接替的 `IpcServer`，客户端不显式 reconnect，
   `request` 在连接失效后自动重连并重试一次。
2. `IPC 队列背压写审计`：`queue_limit=2` 时灌入在途 + 排队请求，超限请求收到
   `IPC queue full` 错误，并且 `ipc.queue_full` 写进 `foundation/audit` 的哈希链。
3. `日志落盘与 14 天保留`：`foundation/log` 的 `FileSink` 真实写盘并清理过期日志。

运行：

```bash
moon test tests/integration
# 或全部 foundation：
scripts/test-foundation.sh --target-dir /tmp/yanxin-foundation-test
```

测试临时文件均在 `/tmp/yanxin-core-integ-*`，用例结束自行删除。
