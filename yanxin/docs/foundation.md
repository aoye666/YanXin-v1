# foundation 模块说明（V1 实现状态）

> 对应 spec：`../../../开发说明/SPEC-foundation.md`；任务账本：`tasks/todo.md`。

## 已实现

| 能力 | 位置 | 状态 |
| --- | --- | --- |
| 数据目录布局 | `foundation/platform` | ✅ `ensure_layout` / `check_layout` / `data_dirs` |
| 配置解析与校验 | `foundation/config` | ✅ YAML→JSON、schema 校验、深度合并 |
| SQLite 存储 | `foundation/storage` | ✅ 内置 3.54.1 amalgamation、WAL、事务、迁移 |
| 结构化日志 | `foundation/log` | ✅ 六级、模块级覆盖、JSONL、按天/大小轮转 |
| 审计日志 | `foundation/audit` | ✅ append-only（hash 链待 Task 14） |
| 密钥保险库 | `foundation/secrets` | ✅ AES-256-GCM、PBKDF2、0600 权限 |
| IPC | `foundation/ipc` | ✅ JSON-RPC over **Unix domain socket**、请求/响应/事件、超时、8MB 上限 |
| 进程 supervisor | `foundation/process` | ✅ 启动、ready、退出码、重启、指数退避 |
| 备份/恢复 | `foundation/storage/backup.mbt` | ✅ 目录式备份 + manifest 校验 |
| CLI | `cmd/yanxin` | ✅ `init` / `doctor` / `serve` / `backup` / `restore` |

## 已知偏差（需要后续收敛）

1. ~~**IPC 传输是 TCP 回环，不是 Unix domain socket**~~ —— **已解决（2026-11-27）**：
   通过 `foundation/ipc/uds.c` 补 `AF_UNIX` C 适配层，MoonBit 侧用公开的
   `@raw_fd.RawFdStream` 做异步读写。详见 `docs/IPC.md`。
2. **supervisor 的 ready 是固定延迟，不是握手**。
   `ready_delay_ms` 只做粗判；后续由子进程通过 IPC 上报 `ready` 事件替换。
3. **审计日志尚未做 hash 链**（Task 14）。

## 数据目录

```
<data-dir>/
├── config.yml      # 全局配置（含 services 列表）
├── agents/         # 每个 Agent 一个子目录
├── data/           # SQLite（yanxin.db）等运行数据
├── plugins/
├── logs/
├── backups/
└── run/
```

## CLI 用法

```bash
yanxin init     --data-dir ~/.yanxin
yanxin doctor   --data-dir ~/.yanxin
yanxin serve    --data-dir ~/.yanxin
yanxin backup   --data-dir ~/.yanxin --out ~/.yanxin/backups/b1
yanxin restore  --data-dir ~/.yanxin-new --from ~/.yanxin/backups/b1
```

`config.yml` 里的 `services` 是 supervisor 要拉起的子服务：

```yaml
services:
  - name: core
    cmd: /usr/local/bin/yanxin-core
    args: ["--data-dir", "/var/lib/yanxin"]
```
