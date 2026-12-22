# foundation 单元测试（tests/unit）

MoonBit 的单元测试惯例是与包同目录的 `*_test.mbt`，因此 foundation 各包的大部分
单测在包内（如 `foundation/ipc/ipc_test.mbt`、`foundation/log/log_test.mbt`）。

本目录按 spec 的 `tests/unit` 布局收拢**跨包纯逻辑**用例（不启动真实 socket、
子进程、数据库）：

- `foundation_unit_test.mbt`：
  - IPC JSON-RPC 编解码往返（request / response / event）与 8MB 单条消息上限；
  - 日志脱敏：敏感 JSON 键、`sk-` / `Bearer` 凭据文本。

运行：

```bash
# 只跑本目录
moon test tests/unit

# 或跑整套 foundation（包内单测 + tests/unit + tests/integration）
scripts/test-foundation.sh
```

覆盖对照：

| 能力 | 包内单测 | 本目录 |
| --- | --- | --- |
| IPC 协议编解码 / 上限 | `foundation/ipc/ipc_test.mbt` | `foundation_unit_test.mbt` |
| IPC 长连接（超时/取消/重连/背压） | `foundation/ipc/ipc_lifecycle_test.mbt` | `tests/integration` |
| 日志脱敏 | `foundation/log/log_test.mbt` | `foundation_unit_test.mbt` |
| 日志轮转与 14 天保留 | `foundation/log/log_test.mbt` | `tests/integration` |
