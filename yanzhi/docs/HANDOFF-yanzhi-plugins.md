# yanzhi-plugins 模块交接（V1）

> spec：`../../../开发说明/SPEC-yanzhi-plugins.md` · 计划：`../../yanxin/tasks/plan-yanzhi-plugins.md` · 账本：`../../yanxin/tasks/todo-yanzhi-plugins.md`
> 最后更新：2026-11-30

## 结论

`yanzhi-plugins` 的 18 个任务完成**纯逻辑层**：世界、陪伴、群聊增强、媒体、研心预设五个包，
`moon check` 0 errors，13 个测试全部通过。插件 sidecar 的进程启动 / 与研心 `plugin-system` 的
运行时接线尚未完成（各包目前是可被 sidecar 入口调用的纯逻辑库）。

## 已验证（有证据）

| 项 | 证据 |
| --- | --- |
| 世界默认模板 / JSON 往返 | `world/world_test.mbt`「默认世界与 JSON 往返」 |
| 60 秒一拍 + 窗口（正常/跨夜） | `world/world_test.mbt`「60 秒一拍与窗口」 |
| 世界工具 status/look/act/say | `world/world_test.mbt`「工具 status/look/act/say」 |
| 世界页 + 事件→World 记忆映射 | `world/world_test.mbt`「世界页与记忆映射」 |
| 世界事件写入 World 记忆桶（真 DB） | `world/world_test.mbt`「事件写入 World 记忆桶」 |
| 情绪衰减 + JSON | `companion/companion_test.mbt`「情绪衰减与 JSON」 |
| 日记 + 主动消息请求 | `companion/companion_test.mbt`「日记与主动消息请求」 |
| 关系合并 | `companion/companion_test.mbt`「关系合并」 |
| 触发判定（@/关键词/随机） | `group/group_test.mbt`「触发判定」 |
| 群文化 + 成员画像 | `group/group_test.mbt`「群文化与成员画像」 |
| 防刷屏（冷却/上限/重复/黑名单） | `group/group_test.mbt`「防刷屏」 |
| 表情包 / 视觉请求 / 语音 | `media/media_test.mbt` |
| 预设 manifest + 人格骨架（无默认人格） | `preset/preset_test.mbt` |

## 关键实现决策

1. **纯逻辑包**：每个插件包先做无 IO 的数据与算法，便于 `moon test` 覆盖；sidecar 入口只做参数转换与宿主 RPC。
2. **世界 60 秒一拍**用 `now_ms / 60000` 计算 tick，窗口按本地分钟判定（支持跨夜）。
3. **世界事件写 World 桶**：`write_event_to_memory` 直接调 `memory.write_memory`（visibility=world），私聊可召回。
4. **主动消息只请求**：`ProactiveRequest` 输出 reason/urgency/quiet_hours，频率与配额由核心治理。
5. **预设不预置人格**：`persona_skeleton` 只有说明骨架，测试断言不含具体人格文案。

## 已知偏差

1. **插件 sidecar 未接线**：五个包尚未编译成独立 `yanzhi-*` 可执行文件，也未通过 `plugin-system` 的 manifest / RPC 启动（当前是库 + manifest 构造）。
2. **世界 tick 循环未接线**：`advance` 纯函数完成，真实 60 秒循环需 sidecar 用 `scheduler` 或 async 定时驱动。
3. **图片理解只构造请求**：`build_vision_request` 未实际调用 `llm-gateway`。
4. **语音只给元数据**：不做编解码与实时通话。
5. **群管动作只留配置**：禁言/踢人需 `channel-gateway` 的 GroupAdmin 动作（已支持编码）。
6. **研心预设的 console_pages 未实现**：manifest 与骨架就绪，控制台 iframe 页面待 `web-console` 插件页面宿主完成。

## 下一模块入口

`yanzhi-agent`：把五组插件 + 四模式 + 默认世界模板 + 渠道配置组装成可安装的官方 Agent 发行包。
