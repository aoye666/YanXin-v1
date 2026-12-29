# Task List: channel-gateway — V1

> Plan: `tasks/plan-channel-gateway.md` · Spec: `../../../开发说明/SPEC-channel-gateway.md`

## Phase 1: 统一模型与协议解析

- [x] Task 01: 统一消息模型 + 能力矩阵
- [x] Task 02: OneBot 11 事件解析
- [x] Task 03: Milky 事件解析
- [x] Task 04: QQ 官方事件解析（复用旧 moon/qqbot）

## Phase 2: 存储、身份与路由

- [x] Task 05: 账号注册表 + 迁移
- [x] Task 06: owner 身份表 + 群成员档案
- [x] Task 07: 配置驱动路由

## Phase 3: 动作编码与连接

- [x] Task 08: 三协议动作编码
- [x] Task 09: WebSocket 连接管理 + 重连退避
- [x] Task 10: 网关进程 IPC

## Phase 4: 验证与文档

- [x] Task 11: 假 server 集成测试
- [x] Task 12: 连续 10 次不 flake
- [x] Task 13: 文档与交接
