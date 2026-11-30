# foundation 基准

运行：`./scripts/bench-foundation.sh`

## 基线（2026-11-26T06:29:14Z，Linux x86_64，native release）

| 项 | 耗时 |
| --- | --- |
| `yanxin init`（建目录 + SQLite） | 11 ms |
| `yanxin doctor`（5 次） | 8–10 ms |
| `yanxin backup`（空库 + 配置） | 12 ms |
| `yanxin restore` | 10 ms |

## 对照 spec 的 Success Criteria

| 指标 | 目标 | 实测 |
| --- | --- | --- |
| 冷启动到 health ready | < 2 s | 约 0.01 s（仅 CLI 路径，未含子服务） |
| IPC 本地 P95 往返 | < 5 ms | 见下（待补基准脚本） |

## 待补

- IPC 往返 P95 基准（需要独立进程测量）
- 1 小时 soak（`scripts/soak-foundation.sh`）
- 1 万条记忆检索 P95（属 memory 模块）
