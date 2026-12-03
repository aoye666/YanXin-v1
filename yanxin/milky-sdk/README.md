# milky-sdk（MoonBit）

Milky 协议的**纯 MoonBit SDK**，功能对齐 [`notnotype/milky-python-sdk`](https://github.com/notnotype/milky-python-sdk)。
不含任何 TypeScript：HTTP / WebSocket / SSE 全部走 `moonbitlang/async`，目标平台 native。

## 与 Python SDK 的对应关系

| Python | 本包 | 说明 |
| --- | --- | --- |
| `models.py` 全部枚举 | `models.mbt` | `Sex` / `Role` / `MessageScene` / `ImageSubType` / `RequestState` / `NotificationType` / `EventType` |
| 实体 | `models.mbt` | `FriendCategoryEntity` / `FriendEntity` / `GroupEntity` / `GroupMemberEntity` / `GroupAnnouncementEntity` / `GroupFileEntity` / `GroupFolderEntity` / `FriendRequest` |
| 入站消息段（13 种） | `IncomingSegment` | `Text` / `Mention` / `MentionAll` / `Face` / `Reply` / `Image` / `Record` / `Video` / `File` / `Forward` / `MarketFace` / `LightApp` / `Xml` |
| 出站消息段（9 种） | `OutgoingSegment` | `Text` / `Mention` / `MentionAll` / `Face` / `Reply` / `Image` / `Record` / `Video` / `Forward` |
| `FriendMessage` / `GroupMessage` / `TempMessage` | `IncomingMessage` | 判别联合，`parse` 按 `message_scene` 分派 |
| `GroupNotification`（5 类判别联合） | `GroupNotification` | `JoinRequest` / `AdminChange` / `MemberKick` / `MemberQuit` / `InvitedJoinRequest` |
| API 响应模型 | `models.mbt` | `ApiResponse` / `LoginInfo` / `ImplInfo` / `UserProfile` / `SendMessageResult` / `ResourceTempUrl` / `UploadFileResult` / `FileDownloadUrl` / `CreateFolderResult` / `IncomingForwardedMessage` / `GroupEssenceMessage` |
| `MilkyClient` / `AsyncMilkyClient` | `MilkyClient` | 58 个公开 API 方法（系统 / 消息 / 好友 / 群 / 文件），两份 Python 客户端的 API 面一致，故本包只保留一份 |
| `events_sse()` / `events_ws()` | `events.mbt` | 回调式事件流（`RawEventHandler`）；断线重连由调用方循环 |
| `MilkyBot` | `bot.mbt` | `on` / `on_message` / `on_mention` / `on_command` / `reply` / `send` / `start` / `run` / `startup` / `bot_id` / `is_mentioned` / `message_text` |
| `message2text` | `message2text` | 输出格式逐段对齐（见下） |
| `parse_incoming_message` / `parse_group_notification` | 同名函数 | 后者未知 `type` 返回 `None`（Python 会抛校验错） |

`message2text` 的逐段输出（与 Python 完全一致）：

| 段 | 文本 |
| --- | --- |
| `text` | 原文 |
| `mention` | `[at:<user_id>]` |
| `mention_all` | `[at:all]` |
| `face` | `[face:<face_id>]` |
| `reply` | `[reply:<message_seq>]` |
| `image` / `record` / `video` | `[image]` / `[record]` / `[video]` |
| `file` | `[file:<file_name>]` |
| `forward` | `[forward]` |
| 其余 | `[<type>]` |

带发送者前缀：`message2text_with_sender` / `message2text_event_with_sender`（群成员优先群名片，好友优先备注，临时会话用 QQ 号）。

## 与 Python SDK 的差异（有意为之）

1. **id 用 `String`**：QQ 号 / `message_seq` / 文件大小超过 32 位，Python 用 `int`，MoonBit 用字符串避免截断；发请求时 `jid()` 会转成 JSON 数字（与 Python 的 int 参数一致）。
2. **事件流是回调而非 async generator**：MoonBit 侧用 `events_sse(handler)` / `events_ws(handler)`，语义等价。
3. **错误是 `suberror MilkyError`**：`MilkyApiError(retcode, message)` / `MilkyHttpError(status, message)`，对应 Python 的 `MilkyError` / `MilkyHttpError`。
4. **`MilkyBot` 没有装饰器**：Python 用 `@bot.on_command("help")`，这里直接 `bot.on_command("help", handler)`。

## 额外：OneBot v11 互转（`onebot.mbt`）

研心的通信层吃 OneBot v11，所以本包额外提供：

- `to_onebot_event(event, self_id, owner_id)`：Milky `message_receive` → OneBot `message` 事件；
- `onebot_text(segments)`：OneBot 风格文本（`@123` / `[图片]`），与 `message2text` 的 Python 格式刻意分开；
- `outgoing_from_onebot(message)`：OneBot 消息段 → `OutgoingSegment`。

## 快速开始

```moonbit
async fn main {
  let client = MilkyClient::new("http://127.0.0.1:3000", access_token="")
  let info = client.get_login_info() catch { _ => return }
  println("登录账号：\{info.uin} \{info.nickname}")

  let groups = client.get_group_list() catch { _ => [] }
  println("群数量：\{groups.length()}")
}
```

Bot：

```moonbit
async fn main {
  let bot = MilkyBot::new("http://127.0.0.1:3000", self_id="3000000001")
  bot.on_command("help", async fn(event, args) {
    bot.reply(event, "帮助：\{args}") catch { _ => () }
  })
  bot.on_message(async fn(event) {
    if bot.is_mentioned(event) {
      bot.reply(event, "在呢") catch { _ => () }
    }
  })
  bot.start() catch { _ => () }
}
```

## 生产使用

研心与 Yogurt 之间的桥 `cmd/milky-bridge` 用的就是本包：

```
Yogurt（十堰）←WS— milky-bridge（香港，本包）—WS→ 研心 OneBot
```

## 测试

```bash
cd yanxin-v1/yanxin
moon test -p aoye/yanxin/milky-sdk
```

当前 **20 项单测**，覆盖：

- 模型：好友/群消息解析、13 段 `message2text`、5 类通知判别、未知段回落、事件归类、发送者取名；
- 客户端：`get_login_info` 真实 HTTP 往返、API 错误抛 `MilkyApiError`、`send_private_message` / `send_group_message` 的请求路径与请求体；
- 事件：SSE / WebSocket URL 与 token 拼接；
- Bot：命令分发、`on_message` 场景过滤；
- OneBot：事件转换与出站段转换。
