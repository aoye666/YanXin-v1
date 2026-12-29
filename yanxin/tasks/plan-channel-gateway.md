# Plan: channel-gateway — V1

> Spec: `../../../开发说明/SPEC-channel-gateway.md` · 账本：`tasks/todo-channel-gateway.md`

## 目标与边界

协议无关的消息接入层：统一消息模型 + 三协议适配（Milky / QQ 官方 / OneBot 11）+ 账号注册表 + 路由 + 身份。
**不做**会话、记忆、世界、群聊触发策略等业务（归 core / `yanzhi-plugins`）。

## 阶段划分

### Phase 1：统一模型与协议解析

| 任务 | 内容 | 验收 | 规模 |
| --- | --- | --- | --- |
| Task 01 | 统一消息模型 + 能力矩阵 | 模型构造 / 能力查询 | M |
| Task 02 | OneBot 11 事件解析 | 文本 / 图片 / 表情 / 文件 / 引用 / @ | M |
| Task 03 | Milky 事件解析 | `message_receive` 三类场景段解析 | M |
| Task 04 | QQ 官方事件解析（复用旧 `moon/qqbot`） | C2C / 群 @ → 统一模型 | M |

### Phase 2：存储、身份与路由

| 任务 | 内容 | 验收 | 规模 |
| --- | --- | --- | --- |
| Task 05 | 账号注册表 + 迁移 | 增删改查 / 启用禁用 / 凭据引用 | M |
| Task 06 | owner 身份表 + 群成员档案 | 多平台绑定 / 群内隔离 | M |
| Task 07 | 配置驱动路由 | 账号默认 + 按群覆盖 | S |

### Phase 3：动作编码与连接

| 任务 | 内容 | 验收 | 规模 |
| --- | --- | --- | --- |
| Task 08 | 三协议动作编码 | SendMessage / Recall / GroupAdmin 编码 | M |
| Task 09 | WebSocket 连接管理 + 重连退避 | 断线重连 / 状态可查 / 指数退避 | L |
| Task 10 | 网关进程 IPC | 事件上行 / 动作下行（假 core） | M |

### Phase 4：验证与文档

| 任务 | 内容 | 验收 | 规模 |
| --- | --- | --- | --- |
| Task 11 | 假 server 集成测试 | 收消息 → 上报 → 回复全链路 | M |
| Task 12 | 连续 10 次不 flake | 测试稳定 | S |
| Task 13 | 文档与交接 | `docs/channel-gateway.md` + `HANDOFF-channel-gateway.md` | S |

## 风险与缓解

| 风险 | 缓解 |
| --- | --- |
| 协议文档漂移 | 解析逻辑全部纯函数 + 表驱动测试，协议变更只改适配器 |
| WebSocket 长连接不稳 | 指数退避 + 单账号隔离；假 server 测重连 |
| 多 AppID 连接互斥 | 网关启动时检测同 AppID 多账号并告警（不阻塞） |
| 消息段顺序丢失 | 解析保持原始顺序，测试覆盖「文本 + 多图」混合 |
| 凭据泄漏 | 配置只存 `key_ref`，启动时从 vault 解析，日志脱敏 |
