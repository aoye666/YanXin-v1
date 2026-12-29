# scheduler 模块交接（V1）

> spec：`../../../开发说明/SPEC-scheduler.md` · 计划：`tasks/plan-scheduler.md` · 账本：`tasks/todo-scheduler.md`
> 最后更新：2026-11-27

## 结论

`scheduler` 的 12 个任务完成 9 个（Task 10-12 的「与 plugin-system 集成」与文档部分完成，
真进程集成测试留作后续）。全仓 149 个测试通过，`moon check` 0 errors。

## 已验证（有证据）

| 项 | 证据 |
| --- | --- |
| cron 全通配 | `cron_test.mbt`「全通配」 |
| cron 时段 + 星期 | `cron_test.mbt`「时段 + 星期」 |
| cron 列表与步长 | `cron_test.mbt`「列表与步长」 |
| cron 非法表达式 | `cron_test.mbt`「非法表达式」 |
| 周日 7 归一 | `cron_test.mbt`「周日 7 归一成 0」 |
| 本地时间分解 | `cron_test.mbt`「本地时间分解」 |
| next_after 同天/跨天 | `cron_test.mbt` ×2 |
| matches | `cron_test.mbt`「命中与不命中」 |
| 窗口正常/跨夜 | `window_test.mbt` ×2 |
| 窗口非法输入 | `window_test.mbt`「非法输入」 |
| interval / once | `window_test.mbt` ×2 |
| 窗口判定 | `window_test.mbt`「窗口判定」 |
| 持久化 CRUD | `runner_test.mbt`「保存 / 加载 / 删除」 |
| 禁用不加载 | `runner_test.mbt`「禁用的任务不加载」 |

## 关键实现决策

1. **时间用 `Double` 承载**：epoch 毫秒超出 32 位 `Int`；`Job` 的 `next_fire_at` / `last_fired_at` 用 `Double?`。
2. **`once` 的 `spec` 用 `@json.parse`**：`parse_int` 返回 32 位 `Int`，epoch 毫秒会溢出。
3. **`StringView::split` 返回 `Iter`**：要先 `.collect()` 才能索引。
4. **`civil_from_days` 的 `if` 表达式需要括号**：`(if z >= 0L { z } else { z - 146096L }) / 146097L`，否则 `/` 被当成语句分隔。

## 已知偏差

1. 1 秒轮询（不是精确定时器）。
2. 不做 DST。
3. 无补触发。
4. 与 `plugin-system` 的集成（定时事件推给插件）未接线，留作后续。

## 下一模块入口

`tool-runtime`：需要
- 工具的定时执行（`scheduler` 触发 → 工具调用）；
- 沙箱执行（PTY 已就绪）。

`channel-gateway`：定时消息投递由 `scheduler` 触发、`channel-gateway` 发送。
