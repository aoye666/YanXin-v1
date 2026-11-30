# Spec: channel-gateway — V1

> Module id: `channel-gateway`
> Repository: `yanxin`
> Status: draft
> 依据：`CAPABILITY-MAP.md`、`SPEC-foundation.md`、`SPEC-agent-engine.md`
> 上游决策：Q9（Milky 主 + QQ 官方 + OneBot 11 兼容）、Q69（消息类型）、Q98（路由配置驱动）、Q99（跨渠道身份）、Q102（不做清单）

## Objective

为研心提供**协议无关的消息接入层**：核心只认识统一的 `MessageEvent` / `MessageSegment` / `BotAction`，
具体协议（Milky / QQ 官方 / OneBot 11）只是网关里的适配器。

`channel-gateway` 负责：连接管理（WebSocket / HTTP 长轮询 / 重连退避）、账号注册表、消息解析与编码、
能力矩阵声明、路由上报表（账号 → Agent）；**不保存业务状态**（会话、记忆、世界都在 core / 对应模块）。

### 用户故事

- 作为用户，我在配置里加一个 QQ 账号（Milky 或官方 API），绑定到某个 Agent，它就能收发消息。
- 作为用户，我换一个协议端（比如从 OneBot 迁到 Milky），只改配置，不换 Agent、不改人格。
- 作为用户，我在 WebUI 能看到每个渠道「支持 / 部分支持 / 不支持」哪些消息类型。
- 作为运维者，某个渠道断开后自动重连，重连失败不拖垮其他渠道。
- 作为 Agent，我只看到统一的 `MessageEvent`，不用知道消息来自哪个协议。

## Tech Stack

- MoonBit native
- WebSocket：`moonbitlang/async/websocket`（RFC 6455 客户端）
- HTTP：`moonbitlang/async/http`（Milky HTTP API / QQ 官方 API / OneBot HTTP）
- 传输到 core：`foundation/ipc`（JSON-RPC over UDS）
- 凭据：`foundation/secrets` 的 vault 引用（配置只写 `key_ref`）
- 持久化：`foundation/storage`（账号注册表 / 身份表 / 群成员档案）

## Project Structure

```text
yanxin/channel-gateway/
├── model.mbt        # MessageEvent / MessageSegment / BotAction / Sender / ChannelKind
├── capability.mbt   # 能力矩阵（text/image/voice/video/file/quote/at/face/recall/group_admin）
├── adapter.mbt      # ChannelAdapter trait（start / send / stop / 状态）
├── registry.mbt     # 账号注册表（channel_accounts 表：协议 / 凭据引用 / 绑定 Agent / 启用）
├── router.mbt       # 配置驱动路由（账号默认 Agent + 按群 / 联系人覆盖）
├── identity.mbt     # owner 身份表 + 群成员档案（渠道 + 平台用户 ID，群内隔离）
├── onebot11.mbt     # OneBot 11 事件解析 / 动作编码
├── milky.mbt        # Milky 事件解析 / 动作编码
├── qqofficial.mbt   # QQ 官方 Bot API 解析 / 编码（复用旧研心 qqbot）
├── schema.mbt       # 迁移（channel_accounts / identities / group_members）
└── gateway.mbt      # 网关进程：多账号连接管理、重连、事件上行 / 动作下行
```

## 统一消息模型

```moonbit
pub struct MessageEvent {
  id : String                 // 渠道内唯一消息 id
  channel : String            // "milky" / "qq-official" / "onebot11"
  account_id : String
  scene : MessageScene        // Private / Group
  group_id : String?          // 群聊时存在
  sender : Sender             // { user_id, nickname, is_owner }
  segments : Array[MessageSegment]
  timestamp_ms : Double
  raw : Json                  // 原始载荷（排障用，不入会话）
}

pub enum MessageSegment {
  Text(String)
  Image { url : String, file : String? }
  Face(String)                // 表情包 / 表情 id
  File { name : String, url : String }
  At(String)                  // 平台用户 id
  Quote(String)               // 被引用消息 id
  Voice(String)
  Video(String)
  Unknown(String)
}

pub enum BotAction {
  SendMessage { scene : MessageScene, target_id : String, segments : Array[MessageSegment], reply_to : String? }
  Recall { message_id : String }
  GroupAdmin { action : String, group_id : String, user_id : String }
}
```

- 所有适配器把协议载荷解析成这个模型；发送时反向编码。
- `raw` 只用于排障与审计，不进上下文。

## 渠道分级与能力矩阵

| 渠道 | 状态 | 传输 | 能力 |
| --- | --- | --- | --- |
| Milky | 官方支持（主） | HTTP + WebSocket | 文本 / 图片 / 语音 / 视频 / 文件 / 引用 / @ / 表情 / 撤回 / 基础群管 |
| QQ 官方 | 官方支持 | WebSocket + HTTP | 文本 / 图片 / 表情 / 文件；私聊 C2C + 群 @ |
| OneBot 11 | 兼容档 | WebSocket / HTTP | 文本 / 图片 / 表情 / 文件 / 引用 / @；只保证迁移所需基础消息与群管 |
| Satori | 实验 | — | 第一版不实现，仅保留类型位 |
| Telegram | 实验 | — | 第一版不实现，仅保留类型位 |

能力矩阵按账号在注册表里落库，WebUI 读取展示「支持 / 部分支持 / 不支持」。
每个适配器在 `capability.mbt` 声明自己的能力，不允许静默降级。

## 账号与路由

```yaml
channels:
  accounts:
    - id: qq-main
      protocol: milky            # milky / qq-official / onebot11
      endpoint: ws://127.0.0.1:3001
      key_ref: milky-main        # vault 引用，不写明文
      agent: yanzhi-main
      enabled: true
      routes:
        - kind: group
          group_id: "123456"
          agent: yanzhi-group      # 按群覆盖
```

- **账号 → Agent**：默认绑定；`routes` 支持按群 / 联系人覆盖（Q98）。
- **私聊**：统一识别为 owner（Q99 owner 身份表），进陪伴模式。
- **群聊**：按群归属到群记忆桶；触发策略在 `yanzhi-plugins`，不在网关。
- **凭据**：`key_ref` 只存引用名，真实密钥在 `foundation/secrets` vault。

## 身份模型（Q99）

| 表 | 字段 | 说明 |
| --- | --- | --- |
| `identities` | `id, channel, platform_user_id, owner` | owner 身份表；同一 owner 可绑多个平台 ID |
| `group_members` | `id, channel, group_id, platform_user_id, nickname, first_seen, last_seen` | 群成员档案；按「渠道 + 平台用户 ID」群内建档，**不跨群合并** |

- 私聊识别：查 `identities` 是否 owner。
- 群成员：每个群独立档案，昵称 / 活跃时间可被群聊插件消费。

## 网关进程模型

- 一个 `yanxin-gateway` 进程可跑多个账号连接（每账号一个 `ChannelAdapter`）。
- 每个连接独立协程：读循环（事件 → core）、写队列（core 动作 → 协议）、心跳 / 重连。
- 重连：指数退避（1s → 2s → 4s … 上限 60s），连续失败标记 `degraded`，不影响其他账号。
- 事件上行：`event/message.received`（JSON）；动作下行：`action/send` / `action/recall` 等。
- 网关**无状态**：崩溃重启后从注册表恢复账号列表。

## Boundaries

- **Always：**
  - 核心不感知具体协议：所有协议逻辑只在 `channel-gateway`
  - 凭据只从 vault 取，配置里只出现 `key_ref`
  - 每个账号独立重连，单账号故障不影响其他账号
  - 解析失败的消息进审计日志，不静默丢弃
- **Ask first：**
  - 新增官方支持渠道
  - 改变统一消息模型（`MessageEvent` / `MessageSegment` / `BotAction`）
  - 改变能力矩阵字段
- **Never：**
  - 在网关里保存会话 / 记忆 / 世界状态
  - 把明文密钥写进 `config.yml`
  - 在核心代码里判断具体协议类型

## Testing Strategy

- 单元：三协议载荷 → `MessageEvent` 解析（正常 / 缺字段 / 未知段 / 多图顺序）。
- 单元：`BotAction` → 协议发送体编码（文本 / 图片 / 引用 / @）。
- 单元：能力矩阵合并与「部分支持」判定。
- 集成：假 WebSocket / HTTP server 跑通「收一条消息 → 上报 core → 发一条回复」。
- 路由：账号默认 + 按群覆盖。
- 身份：owner 多平台绑定、群成员不跨群合并。
- 不访问真实 QQ / 不依赖真实协议端。

## Success Criteria

1. 三协议解析：OneBot 11 / Milky / QQ 官方 的文本、图片、表情包、文件、引用、@ 都能转成统一模型。
2. 动作编码：`SendMessage` 能按目标协议编码并发出（假 server 验证）。
3. 账号注册表：增删改查、启用/禁用、凭据只存引用。
4. 路由：账号默认 Agent + 按群覆盖生效。
5. 身份：owner 私聊统一识别；群成员按群独立建档。
6. 能力矩阵：每账号可查询支持/部分支持/不支持。
7. 断线重连：假 server 断开后按退避重连，状态可查。
8. 与 `agent-engine` 的 IPC 事件 / 动作往返跑通（假 core）。

## Out of Scope (Deferred)

- Satori / Telegram / Discord / Matrix / KOOK / 飞书 / 钉钉 / 企业微信（后续渠道插件）
- 微信个人号（Q102：合规与封号风险，不纳入）
- 群管插件 / 群文化 / 成员画像业务（`yanzhi-plugins`）
- 消息计费 / 多租户（Q102）
- 图片生成 / 浏览器自动化（Q102）

## Open Questions

1. **Milky 的 WebSocket 事件格式**：已核对官方文档（`milky.ntqqrev.org/guide/communication`）——事件推送 `GET /event` 升级 WebSocket，事件为 `{time, self_id, event_type: "message_receive", data: {message_scene: "friend"|"group", peer_id, message_seq, sender_id, time, segments: [{type, data}]}}`；API 为 `POST /api/:action`，响应 `{status: "ok", retcode: 0, data: {}}`；鉴权 `Authorization: Bearer <access_token>` 或 `?access_token=`。实现按此格式。
2. **QQ 官方一个 AppID 只能一个连接来源**：多账号并存是否需要在网关层做连接互斥提示（先记录，不阻塞）。
3. **OneBot 11 兼容档是否包含 HTTP POST 上报**：首版先做 WebSocket，HTTP 视迁移需求补。
