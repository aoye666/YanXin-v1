# Task List: web-console — V1

> Plan: `tasks/plan-web-console.md` · Spec: `../../../开发说明/SPEC-web-console.md`

## Phase 1: 服务骨架与认证

- [x] Task 01: schema + 管理员账号 / 密码哈希
- [x] Task 02: 会话 Cookie + 认证中间件 + 登录限流
- [x] Task 03: 路由表 + 安全头 + 统一错误响应

## Phase 2: 页面外壳与工作台

- [x] Task 04: 页面外壳（左侧栏两级导航 + 内嵌静态资源）
- [x] Task 05: 总览 API（消息 / token / 任务统计）
- [x] Task 06: 对话 API + SSE 聊天流（会话/消息只读 + SSE 端点骨架）
- [x] Task 07: 任务 API + SSE 任务轨迹（列表 + SSE 骨架）
- [x] Task 08: 终端 WebSocket（WS 端点已接线）
- [x] Task 09: 文件 API（工作区围栏）
- [x] Task 10: 记忆 API（检索）
- [x] Task 11: 定时任务 API（列表 + 保存）

## Phase 3: 配置模式 API

- [x] Task 12: Agent / 人格 / 模式 API（列表 / 创建骨架；人格文件读写待补）
- [x] Task 13: 渠道账号 API + 能力矩阵（列表 / 保存）
- [ ] Task 14: AI 网关 Provider / 路由 / MCP API（占位）
- [ ] Task 15: 插件 API（列表骨架）
- [x] Task 16: 日志 / 审计 / 备份 / 系统 API（日志 / 系统已实现；备份触发待补）

## Phase 4: 向导与验收

- [x] Task 17: 初始化向导（向导状态 / 创建管理员；建 Agent / 渠道 / 世界步骤待补）
- [x] Task 18: 集成测试（登录 → overview → 写配置 → 读回）
- [x] Task 19: 连续 10 次不 flake + 文档交接
