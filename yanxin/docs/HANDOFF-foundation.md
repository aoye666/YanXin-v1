# foundation 模块交接（V1）

> spec：`../../../开发说明/SPEC-foundation.md` · 计划：`tasks/plan.md` · 账本：`tasks/todo.md`
> 最后更新：2026-11-27（阶段 1 可行性验证全部完成）

## 结论

`foundation` 的 15 个任务全部勾完，且阶段 1 的 4 项可行性验证（UDS / PTY / B1 / B2）已全部落地。
当前 `moon check` 0 errors、`moon test` 62 passed、`moon fmt --check` 干净。

## 已验证（有证据）

| 项 | 证据 |
| --- | --- |
| 数据目录布局 | `foundation/platform/platform_test.mbt`；CLI `init` 实测 |
| 配置解析 / schema / 合并 | `foundation/config/config_test.mbt`（5 例） |
| SQLite 打开/事务/WAL/迁移 | `foundation/storage/db_test.mbt`、`migrations_test.mbt` |
| 备份/恢复 | `foundation/storage/backup_test.mbt` + CLI 实测 |
| 日志级别/轮转 | `foundation/log/log_test.mbt` |
| 脱敏 | `foundation/log/log_test.mbt`（JSON + 文本） |
| 审计哈希链与篡改检测 | `foundation/audit/audit_test.mbt`（含 SHA-256 已知向量） |
| 密钥保险库 | `foundation/secrets/secrets_test.mbt` |
| **IPC over UDS** | `foundation/ipc/uds_test.mbt`（往返 / sockaddr_un 布局 / 超长路径）+ `ipc_test.mbt` |
| **PTY 会话** | `foundation/process/pty_test.mbt`（容器内 SKIP，宿主机实测通过） |
| supervisor 重启/状态/取消 | `foundation/process/supervisor_test.mbt` |
| CLI init/doctor/serve/gateway/backup/restore | 手工实测（见下） |

## 手工实测记录

```text
$ yanxin init --data-dir /tmp/x
初始化完成：/tmp/x
$ yanxin doctor --data-dir /tmp/x
{"ok":true,...,"db":true,"db_version":0,"missing":[]}
$ yanxin backup --data-dir /tmp/x --out /tmp/x/b1
备份完成：/tmp/x/b1
$ yanxin restore --data-dir /tmp/x-new --from /tmp/x/b1
恢复完成：/tmp/x-new
```

SIGTERM 优雅退出（2026-11-27 修复后实测）：

```text
$ yanxin gateway --data-dir /tmp/probe3 &
SigBlk = 0000000000014202     # SIGINT + SIGUSR1 + SIGTERM + SIGCHLD 已屏蔽
$ kill -TERM $!
{"event":"gateway_start",...}
{"event":"gateway_stop"}       # ← 修复前不会打印
$ # 端口已释放；退出码 143 是 async 库 terminate_process_by_signal 主动 raise 的设计行为
```

PTY 在宿主机（Ubuntu 24.04，`/dev/pts` 可用）实测：

```text
posix_openpt=3 errno=0 (Success)
ptsname=/dev/pts/0
read 16: hello-from-pty
exit status=0
```

## 未完成 / 已知偏差

1. **supervisor 的 ready 是固定延迟**（`ready_delay_ms`），不是子进程握手。
   正确做法：子进程 ready 后通过 IPC 发 `service.ready` 事件，supervisor 等待该事件。
2. **IPC 没有取消（cancel）语义**。当前只有超时；长请求取消需在协议里加 `cancel` 方法 + 请求 ID 关联。
3. **没有断线重连**。`IpcClient` 是一次连接；重连逻辑留给调用方（core/gateway 各自实现）。
4. **审计日志没有文件锁**。多进程同时写同一审计文件会交错；V1 假设只有 core 写。
5. **PTY 在开发容器（Landlock/seccomp 沙箱）里 `openpt` 返回 `EACCES`**，属环境限制；
   测试做能力探测并明确 SKIP，真实验证在宿主机。生产是 systemd 直跑，不受影响。
6. **`@http.Server::run_forever` 与外层 task group 嵌套时，同进程 client 拿不到调度**（B1）。
   生产里网关是独立进程（curl 打），已手工验证；测试改用「手动 accept 一次」覆盖
   `handle_request` 的真实 HTTP 往返。

## 本模块新增的 MoonBit 踩坑（2026-11-27）

| 坑 | 真相 |
| --- | --- |
| `moonbitlang/async` 的 `internal/` 包 | **不能跨项目 import**（internal 可见性规则）；`event_loop` / `fd_util` 都在里面 |
| UDS 的公开 API | `@socket` 只有 TCP；UDS 必须走 C 适配层 + 公开的 `@raw_fd.RawFdStream` |
| `Bytes` 下标赋值 | `out[i] = b'\x01'` 编译不过（`Type Bytes has no method op_set`）；用 `FixedArray[Byte]` 再 `Bytes::from_array` |
| async 取消与 `catch` | **取消是协作式的，`catch` 捕获不到**；清理必须放 `defer`，否则 `*_stop` 日志永不打印（B2 根因） |
| C stub 的特性宏 | `posix_openpt` / `grantpt` / `TIOCSCTTY` 需要 `#define _XOPEN_SOURCE 600` + `_GNU_SOURCE`，且必须在任何 `#include` 之前 |
| C 侧 `int64_t` 打包返回值 | `Int64::to_int()` 返回 `Int32`，可用于把两个 int32 打包成一个返回值绕过 FFI 多返回值限制 |
| 多行 `#|` 字符串 | 里面的 `\{...}` 是字面量，不能插值；要拼接就用普通字符串 + `+` |

## 下一模块入口

`agent-engine`：需要
- `foundation/storage` 的会话/任务表；
- `llm-gateway` 的 `chat_with_route` / `chat_with_route_stream` 作为模型调用面；
- `foundation/ipc` 的请求/事件（UDS 已就绪）。
