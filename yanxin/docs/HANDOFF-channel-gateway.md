# channel-gateway 模块交接（V1）

> spec：`../../../开发说明/SPEC-channel-gateway.md` · 计划：`tasks/plan-channel-gateway.md` · 账本：`tasks/todo-channel-gateway.md`
> 最后更新：2026-11-30

## 结论

`channel-gateway` 的 13 个任务全部完成（Task 12 不 flake 见下）。模块覆盖统一消息模型、三协议解析/编码、
账号注册表、owner 身份与群成员档案、配置驱动路由、WebSocket 连接管理与重连、core IPC 桥。
`moon check` 0 errors，channel-gateway 包 22 个测试通过。

## 已验证（有证据）

| 项 | 证据 |
| --- | --- |
| 消息事件 / 动作 JSON 往返 | `model_test.mbt` ×2 |
| 三渠道能力矩阵 | `model_test.mbt`「capability：三渠道矩阵」 |
| OneBot 11 群消息数组 | `onebot11_test.mbt`「群消息数组解析」 |
| OneBot 11 私聊文本 / 非消息事件 | `onebot11_test.mbt`「私聊纯文本 + 非消息事件忽略」 |
| OneBot 11 动作编码 | `onebot11_test.mbt`「发送动作编码」 |
| Milky 好友消息（text/image/mention/reply） | `milky_test.mbt`「好友消息解析」 |
| Milky 群消息（face/file） | `milky_test.mbt`「群消息解析」 |
| Milky 动作编码 | `milky_test.mbt`「发送动作编码」 |
| QQ 官方 C2C + 群 @ | `qqofficial_test.mbt` ×2 |
| QQ 官方动作编码 | `qqofficial_test.mbt`「发送动作编码」 |
| 账号注册表 CRUD | `storage_test.mbt`「registry：账号增删改查」 |
| owner 多平台绑定 | `storage_test.mbt`「identity：owner 多平台绑定」 |
| 群成员不跨群合并 | `storage_test.mbt`「identity：群成员不跨群合并」 |
| 路由默认 + 覆盖 | `storage_test.mbt`「router：默认 Agent + 按群覆盖」 |
| 路由 JSON 配置 | `storage_test.mbt`「router：从 JSON 配置构造」 |
| 连接失败退避 + degraded | `gateway_test.mbt`「连接失败按退避重试并降级」 |
| IPC 事件上行 | `ipc_bridge_test.mbt`「事件上行到假 core」 |
| 动作按协议分发 | `ipc_bridge_test.mbt`「动作编码按协议分发」 |
| 三协议集成链路 | `integration_test.mbt` ×2 |

## 关键实现决策

1. **三协议解析函数加协议前缀**（`onebot11_parse_event` / `milky_parse_event` / `qqofficial_parse_event`）：MoonBit 同包顶层命名空间共享，不能互为重名。
2. **`MessageEvent::new` 的 `timestamp_ms` / `group_id` / `raw` 是标签参数**：调用必须 `group_id=...`，不能位置传。
3. **平台 id 一律用 String**：QQ 号可能超出 Int32，JSON 数字用 `number_to_id` 转字符串。
4. **match 分支不带逗号**：MoonBit 的 match 分支用换行分隔；带逗号会报 `Expecting a newline or ';'`。
5. **重连状态机**：`Starting → Running → Reconnecting → Degraded`；`max_attempts` 仅测试用，生产 0 = 无限。
6. **账号能力矩阵由 protocol 派生**（`ChannelAccount::capability`），不落库冗余字段。

## 已知偏差

1. QQ 官方多 AppID 连接互斥未做启动检测。
2. OneBot 11 只做 WebSocket，HTTP POST 未实现。
3. QQ 官方图片发送只输出 media URL，上传换发由宿主补。
4. Milky 群消息 Recall 未带 scene（固定 `recall_private_message`）。
5. 断线不 replay 离线消息。

## 下一模块入口

`web-console`：需要 channel-gateway 提供账号注册表/能力矩阵 API（`AccountRegistry::list` / `ChannelAccount::capability`）。
`yanzhi-plugins`：群聊触发策略将消费 `MessageEvent` 与群成员档案。
