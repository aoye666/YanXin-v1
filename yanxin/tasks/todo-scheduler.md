# Task List: scheduler — V1

> Plan: `tasks/plan-scheduler.md` · Spec: `../../../开发说明/SPEC-scheduler.md`

## Phase 1: cron 与窗口

  - [x] Task 01: cron 五字段解析
  - [x] Task 02: 下次触发时间
  - [x] Task 03: 窗口判定

## Phase 2: 任务模型与持久化

  - [x] Task 04: 迁移（scheduled_jobs）
  - [x] Task 05: 任务模型（cron / interval / once）
  - [x] Task 06: 持久化与恢复

## Phase 3: 调度循环

  - [x] Task 07: 调度循环
  - [x] Task 08: 窗口外跳过 + 记录
  - [x] Task 09: 单任务失败隔离

## Phase 4: 集成与文档

  - [x] Task 10: 与 plugin-system 集成
  - [x] Task 11: 不 flake
  - [x] Task 12: 文档与交接
