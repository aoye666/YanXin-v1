# channel-gateway 模块说明（V1）

> 对应 spec：`../../../开发说明/SPEC-channel-gateway.md`；计划：`tasks/plan-channel-gateway.md`；账本：`tasks/todo-channel-gateway.md`。

## 已实现

| 能力 | 位置 | 状态 |
| --- | --- | --- |
| 统一消息模型 | `model.mbt` | ✅ `MessageEvent` / `MessageSegment` / `BotAction` / `Sender` |
| 能力矩阵 | `capability.mbt` | ✅ Milky / QQ 官方 / OneBot 11 三套矩阵 + 查询 |
| OneBot 11 解析 / 编码 | `onebot11.mbt` | ✅ 群 / 私聊消息、文本 / 图片 / 表情 / 文件 / @ / 引用 |
| Milky 解析 / 编码 | `milky.mbt` | ✅ `message_receive`、mention / reply / face / file / image / record / video |
| QQ 官方解析 / 编码 | `qqofficial.mbt` | ✅ C2C + 群 @、图片附件、发送路径 |
| 账号注册表 | `registry.mbt` + `schema.mbt` | ✅ 增删改查 / 启用禁用 / 凭据引用 |
| owner 身份 + 群成员 | `identity.mbt` | ✅ 多平台绑定 / 群内独立建档 |
| 配置驱动路由 | `router.mbt` | ✅ 默认 Agent + 按群 / 联系人覆盖 |
| 连接管理 + 重连 | `gateway.mbt` | ✅ WebSocket 读取、指数退避、状态查询 |
| core IPC 桥 | `ipc_bridge.mbt` | ✅ `event/message.received` 上行、动作按协议编码 |

## 三协议对照

| 维度 | Milky | QQ 官方 | OneBot 11 |
| --- | --- | --- | --- |
| 连接 | `ws://host:port/event` | WebSocket 网关 + HTTP API | WebSocket（正向） |
| 鉴权 | `Authorization: Bearer` | `QQBot <token>` | 可选 token |
| 事件类型 | `event_type=message_receive` | `t=C2C_MESSAGE_CREATE` / `GROUP_AT_MESSAGE_CREATE` | `post_type=message` |
| 发送 API | `POST /api/send_private_message` / `send_group_message` | `POST /v2/users/{openid}/messages` / `/v2/groups/{group_openid}/messages` | `send_private_msg` / `send_group_msg` |
| 能力 | 全量 | 富媒体部分 | 基础 + 群管 |

## 统一模型语义

- `MessageSegment::Image(url, file)`：`url` 是可直接访问的地址（Milky `temp_url` / OneBot `url`），`file` 是协议资源 id。
- `MessageSegment::Quote(message_id)`：Milky 的 `reply.message_seq` / OneBot 的 `reply.id`。
- `BotAction::SendMessage` 的 `reply_to` 为空表示主动消息。
- 所有时间统一 epoch **毫秒**（`Double`）。

## 身份与路由

- owner：`identities` 表按 `(channel, platform_user_id)` 唯一；私聊命中即 owner。
- 群成员：`group_members` 按 `(channel, group_id, platform_user_id)` 唯一，不跨群合并。
- 路由：`Router::resolve(scene, target_id)` 先匹配 `rules`，否则默认 Agent。

## 已知偏差

1. **QQ 官方多账号互斥**：一个 AppID 只能一个连接来源，网关未做启动前检测（spec Open Question 2，记 TODO）。
2. **OneBot 11 只做 WebSocket**：HTTP POST 上报未实现（spec Open Question 3）。
3. **Milky 的 WebSocket 事件与 API** 已按官方文档核对（2026-11-30），若协议端版本不同需按 `milky.mbt` 调整。
4. **QQ 官方图片发送**：`encode_action` 只输出 `media` 列表（图片 URL），真实上传与 `file_info` 换发由宿主补；第一版先保证文本 + 媒体占位。
5. **Recall 的 Milky 编码固定用 `recall_private_message`**：群消息撤回需要 scene，`BotAction::Recall` 未携带 scene，后续补。
6. **WebSocket 重连未做会话恢复**：断线后重新连接，不 replay 离线消息（离线消息由协议端补发或由上层接受丢失）。
