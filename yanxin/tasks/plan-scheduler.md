# Plan: scheduler — V1

> Spec: `../../../开发说明/SPEC-scheduler.md` · 账本：`tasks/todo-scheduler.md`

## 目标与边界

提供时间触发骨架：cron / 间隔 / 一次性 / 窗口。**不做**世界 tick 行为、渠道投递、分布式调度。

## 阶段划分

### Phase 1：cron 与窗口（纯逻辑）

| 任务 | 内容 | 验收 | 规模 |
| --- | --- | --- | --- |
| Task 01 | cron 五字段解析 | `*` / `*/n` / `a-b` / `a,b` / `a-b/n` 全支持；非法表达式给明确错误 | M |
| Task 02 | 下次触发时间 | 月末/闰年/跨年/周日边界正确；日周 OR | L |
| Task 03 | 窗口判定 | 正常/跨夜/星期过滤 | M |

**Checkpoint**：纯逻辑测试全绿。

### Phase 2：任务模型与持久化

| 任务 | 内容 | 验收 | 规模 |
| --- | --- | --- | --- |
| Task 04 | 迁移（`scheduled_jobs`） | 空库迁移 | S |
| Task 05 | 任务模型（cron / interval / once） | 三种 kind 都能算出 `next_fire_at` | M |
| Task 06 | 持久化与恢复 | 重启后恢复 `next_fire_at` | M |

**Checkpoint**：任务 CRUD + 恢复。

### Phase 3：调度循环

| 任务 | 内容 | 验收 | 规模 |
| --- | --- | --- | --- |
| Task 07 | 调度循环（到点触发） | 注入 clock，到点回调 | M |
| Task 08 | 窗口外跳过 + 记录 | 跳过有记录，不投递 | S |
| Task 09 | 单任务失败隔离 | 一个失败不影响其它 | S |

**Checkpoint**：循环稳定性。

### Phase 4：集成与文档

| 任务 | 内容 | 验收 | 规模 |
| --- | --- | --- | --- |
| Task 10 | 与 plugin-system 集成（event/dispatch） | 定时事件可推给插件 | S |
| Task 11 | 不 flake | 连续 10 次 | S |
| Task 12 | 文档与交接 | `docs/scheduler.md` + `HANDOFF-scheduler.md` | S |

**Checkpoint**：spec 的 8 条 Success Criteria 满足。

## 风险与缓解

| 风险 | 缓解 |
| --- | --- |
| 逐分钟扫描性能 | 只扫到下一个匹配（最多 366 天），不扫全部 |
| 时区/DST | 固定 offset（480），不做 DST；未来接 tz 库 |
| 时间戳溢出 | 用 `Int64` / `Double`，不用 32 位 `Int` |
