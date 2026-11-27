# foundation 模块交接（V1）

> spec：`../../SPEC-foundation.md` · 计划：`tasks/plan.md` · 账本：`tasks/todo.md`

## 结论

`foundation` 的 15 个任务全部勾完。29 个测试通过，`moon check` / `moon fmt --check` 干净。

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
| IPC 请求/响应/超时/上限 | `foundation/ipc/ipc_test.mbt`（4 例） |
| supervisor 重启/状态/取消 | `foundation/process/supervisor_test.mbt` |
| CLI init/doctor/serve/backup/restore | 手工实测（见下） |

## 手工实测记录

```text
$ yanxin init --data-dir /tmp/x
初始化完成：/tmp/x
$ yanxin doctor --data-dir /tmp/x
{"ok":true,...,"db":true,"db_version":0,"missing":[]}
$ yanxin serve --data-dir /tmp/x   # config.yml 里 1 个 sleeper 服务
{"event":"serve_start","data_dir":"/tmp/x","services":1}
# SIGTERM 后：serve_exit=143，无残留子进程
$ yanxin backup --data-dir /tmp/x --out /tmp/x/b1
备份完成：/tmp/x/b1
$ yanxin restore --data-dir /tmp/x-new --from /tmp/x/b1
恢复完成：/tmp/x-new
```

## 未完成 / 已知偏差

1. **IPC 用 TCP 回环而非 Unix domain socket**。`moonbitlang/async@0.22.5` 无公开 UDS API。
   需要一层 `AF_UNIX` C 适配（`socket.c` + `connect/accept`），客户端改为路径连接。
2. **supervisor 的 ready 是固定延迟**（`ready_delay_ms`），不是子进程握手。
   正确做法：子进程 ready 后通过 IPC 发 `service.ready` 事件，supervisor 等待该事件。
3. **IPC 没有取消（cancel）语义**。当前只有超时；长请求取消需在协议里加
   `cancel` 方法 + 请求 ID 关联。
4. **没有断线重连**。`IpcClient` 是一次连接；重连逻辑留给调用方（core/gateway 各自实现）。
5. **审计日志没有文件锁**。多进程同时写同一审计文件会交错；V1 假设只有 core 写。
6. **`SIGTERM` 时 supervisor 不输出每个服务的退出状态**，只输出 `serve_stop`。

## 下一模块入口

`llm-gateway`：需要
- `foundation/secrets` 的 vault 读取 provider key；
- `foundation/storage` 的 usage 表；
- `foundation/ipc` 的服务端注册；
- 一个 HTTP 客户端（`moonbitlang/async/http`）。
