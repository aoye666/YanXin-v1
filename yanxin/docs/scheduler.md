# scheduler 模块说明（V1）

> 对应 spec：`../../../开发说明/SPEC-scheduler.md`；计划：`tasks/plan-scheduler.md`；账本：`tasks/todo-scheduler.md`。

## 已实现

| 能力 | 位置 | 状态 |
| --- | --- | --- |
| cron 五字段解析 | `scheduler/cron.mbt` | ✅ `*` / `*/n` / `a-b` / `a,b` / `a-b/n` |
| 下次触发计算 | `scheduler/cron.mbt` | ✅ 逐分钟扫描（最多 366 天） |
| 本地时间分解 | `scheduler/cron.mbt` | ✅ Howard Hinnant 的 `civil_from_days` |
| 开放窗口 | `scheduler/window.mbt` | ✅ 正常时段 / 跨夜 / 星期过滤 |
| 任务模型 | `scheduler/job.mbt` | ✅ cron / interval / once 三种 kind |
| 持久化 | `scheduler/schema.mbt` + `runner.mbt` | ✅ `scheduled_jobs` 表 |
| 调度循环 | `scheduler/runner.mbt` | ✅ 1 秒轮询、到点触发、窗口外跳过 |

## cron 语义

| 字段 | 范围 | 说明 |
| --- | --- | --- |
| 分 | 0–59 | |
| 时 | 0–23 | |
| 日 | 1–31 | |
| 月 | 1–12 | |
| 周 | 0–7 | 0 和 7 都是周日 |

- 「日」与「周」**同时受限**时取 **OR**（标准 cron）。
- 时间一律 epoch **毫秒**（`Double` 承载，`Int` 是 32 位装不下）。
- 时区固定 `tzOffsetMinutes`（默认 480 = 东八区）。

## 窗口

```json
{ "start": "09:00", "end": "18:00", "days": [1, 2, 3, 4, 5] }
```

- `start > end` 表示跨夜（如 `22:00`–`06:00`）。
- `days` 用 ISO 周几（1=周一 … 7=周日）；空 = 每天。
- 窗口只做**判定**：到点但不在窗口内时**跳过**该次触发（不投递、但仍推进 `next_fire_at`）。

## 任务类型

| kind | `spec` 含义 | `next_fire` |
| --- | --- | --- |
| `cron` | 五字段表达式 | 下一分钟匹配时刻 |
| `interval` | 间隔秒数 | `from + spec * 1000` |
| `once` | 触发时刻（epoch ms） | `spec`（已过返回 `None`） |

## 已知偏差

1. **调度循环是 1 秒轮询**（不是事件驱动的精确定时器）：个人服务规模可接受，最坏 1 秒延迟。
2. **不做 DST**：固定 offset，夏令时切换需要手动改 `tzOffsetMinutes`。
3. **没有「补触发」**：进程停机期间错过的触发不会补，只算下一次。
4. **`interval` 的 `spec` 用 Int32**：间隔秒数上限约 68 年，够用。
5. **`once` 的 `spec` 用 `@json.parse` 按 Double 解析**：因为 epoch ms 超出 Int32。
