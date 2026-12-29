# Spec: scheduler — V1

> Module id: `scheduler`
> Repository: `yanxin`
> Status: draft
> 依据：`CAPABILITY-MAP.md`、`SPEC-foundation.md`
> 上游决策：Q96（世界节奏贴近真实时间）、事项十四（窗口调度与 cron）

## Objective

为研心提供**定时与窗口调度**：cron 五字段、固定间隔、一次性任务、开放窗口（时段判定），
全部持久化到 SQLite，进程重启后不丢。

不实现「世界 tick 的具体行为」（归 `yanzhi-plugins`），只提供**时间触发的骨架**。

### 用户故事

- 作为用户，我能让 Agent 每天 9 点发一条早安，或者每 2 小时提醒我喝水。
- 作为用户，我能设置「只在 9:00–18:00 之间打扰我」的窗口。
- 作为运维者，重启进程后定时任务还在，不会丢。
- 作为插件作者，我能用 `scheduler` 注册定时事件，不需要自己算下一次触发。

## Tech Stack

- MoonBit native
- 存储：`foundation/storage`（`scheduled_jobs` 表）
- 定时：`@async.sleep_until` / 事件循环定时器
- 时区：固定 `tzOffsetMinutes`（默认 480，东八区）

## Project Structure

```text
yanxin/scheduler/
├── cron.mbt        # 五字段解析 + 下次触发时间
├── window.mbt      # 开放窗口（时段 + 星期）
├── job.mbt         # 任务模型（cron / interval / once）
├── runner.mbt      # 调度循环（到点触发 → 回调）
└── schema.mbt      # 迁移
```

## 数据模型

```text
scheduled_jobs(
  id TEXT PRIMARY KEY,
  name TEXT NOT NULL,
  kind TEXT NOT NULL,        -- cron | interval | once
  spec TEXT NOT NULL,        -- cron 表达式 / 间隔秒数 / 触发时刻(ms)
  payload TEXT NOT NULL,     -- 触发时投递的 JSON
  window_json TEXT NOT NULL DEFAULT '',  -- 可选窗口
  enabled INTEGER NOT NULL DEFAULT 1,
  next_fire_at INTEGER,      -- 下一次触发（ms）
  last_fired_at INTEGER,
  created_at INTEGER NOT NULL,
  updated_at INTEGER NOT NULL
)
```

## cron 语义

- 五字段：`分 时 日 月 周`（周 `0`/`7` = 周日）。
- 支持 `*`、`*/n`、`a-b`、`a,b`、`a-b/n`。
- 「日」与「周」同时受限时按标准 cron 取 **OR**。
- 时间一律 epoch **毫秒**（`Double` 或 `Int64` 承载，`Int` 是 32 位装不下）。
- 下一次触发：从 `from` 起逐分钟找第一个匹配（最多 366 天）。

## 窗口

```json
{ "start": "09:00", "end": "18:00", "days": [1, 2, 3, 4, 5] }
```

- `days` 用 ISO 周几（1=周一 … 7=周日）；缺省表示每天。
- `start > end` 表示跨夜（如 `22:00`–`06:00`）。
- 窗口只做**判定**（`in_window(now)`），不改变任务本身的触发时间；到点但不在窗口内时**跳过**。

## Boundaries

- **Always：**
  - 时间一律 epoch 毫秒，时区由调用方给
  - 重启后从数据库恢复 `next_fire_at`
  - 到点但不在窗口内 → 记 `skipped`，不投递
  - 出口不 raise（返回 `Result` 或 `Option`），调度循环不因单个任务失败而停
- **Ask first：**
  - 改变 cron 语义（尤其是日/周的 OR 规则）
  - 改变窗口跨夜语义
- **Never：**
  - 在 `scheduler` 里写「世界 tick 的具体行为」
  - 在 `scheduler` 里写渠道投递（归 `channel-gateway`）

## Testing Strategy

- 单元：cron 解析（各字段语法）、下次触发（边界：月末、闰年、跨年、周日）。
- 窗口：正常时段、跨夜、星期过滤。
- 集成：到点触发回调；重启后恢复；窗口外跳过。
- 不依赖真实时间（注入 `now`）。

## Success Criteria

1. 五字段 cron 解析正确，`*/n` / `a-b` / `a,b` / `a-b/n` 都支持。
2. 下次触发时间正确（含月末、闰年、跨年、周日边界）。
3. 日/周同时受限时取 OR。
4. 窗口判定正确（含跨夜与星期过滤）。
5. 任务持久化，重启后恢复 `next_fire_at`。
6. 到点但不在窗口内时跳过并记录。
7. 单个任务失败不影响其它任务。
8. 间隔任务与一次性任务都可用。

## Out of Scope (Deferred)

- 分布式调度（多实例抢占）
- 秒级 cron（第一版最小粒度分钟）
- 任务依赖（DAG）
- 世界 tick 的具体行为（`yanzhi-plugins`）
