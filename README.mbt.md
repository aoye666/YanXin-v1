# 研志（yanzhi）— 官方 Agent 插件集

跑在研心（yanxin）基底上的官方 Agent「研志」插件集。

## 包

| 包 | 内容 |
| --- | --- |
| `world/` | 世界插件：实体 / 地点 / 动作 / 60 秒 tick / 窗口 / 世界页 / World 记忆写入 |
| `companion/` | 陪伴插件：情绪 / 日记 / 主动消息请求 / 关系记忆 |
| `group/` | 群聊增强：触发判定 / 群文化 / 成员画像 / 防刷屏 |
| `media/` | 媒体：表情包 / 图片理解请求 / 语音元数据 |
| `preset/` | 研心预设：manifest / 人格骨架（不预置人格）/ boot.md 自毁 |

## 开发

```bash
# 需要与研心仓库同一 workspace（../moon.work）
moon check
moon test
moon fmt
```

依赖研心基底 `aoye/yanxin@0.1.0`（本地 workspace 解析）。

## 边界

- 不重复实现渠道 / 记忆存储 / 调度 / LLM 客户端（由研心基底提供）。
- 不预置人格内容：`AGENTS.md` / `SOUL.md` / `USER.md` 只给骨架。
- 不做图像生成 / 浏览器自动化（Q102）。
