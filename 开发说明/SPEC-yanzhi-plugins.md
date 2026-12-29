# Spec: yanzhi-plugins — V1

> Module id: `yanzhi-plugins`
> Repository: `yanzhi`
> Status: draft
> 依据：`CAPABILITY-MAP.md`、`SPEC-agent-engine.md`、`SPEC-memory.md`、`SPEC-scheduler.md`、`SPEC-plugin-system.md`
> 上游决策：Q51（官方插件五组）、Q65（四模式全启用）、Q79（世界插件范围）、Q102（不做图像生成）

## Objective

为官方 Agent「研志」提供**五组官方插件**：世界、陪伴、群聊增强、媒体、研心预设。
插件跑在研心基底上，通过 `plugin-system` 的 sidecar 协议注册工具 / 事件 / UI，
复用 `agent-engine`（模式与 Agent 循环）、`memory`（长期记忆）、`scheduler`（定时）。

**不重复实现基底能力**：插件不自己做消息收发、记忆存储、调度、LLM 调用（这些由基底提供）。

### 用户故事

- 作为用户，我装好研志后，小研会在世界里活动、在私聊里主动关心我、在群里按触发策略说话。
- 作为用户，我能看到世界页：地点、实体、发生的事、她的状态。
- 作为群管，我能配置群白名单、冷却、每小时上限、重复内容抑制。
- 作为用户，我能用表情包回应，她也能理解我发的图片。
- 作为开发者，我能照着官方插件写自己的世界 / 陪伴 / 群聊插件。

## Tech Stack

- MoonBit native（插件 sidecar，`plugin-system` 协议）
- 世界：文件 + 配置定义（`world.yml` / 实体 / 地点 / 动作）
- 记忆：`memory` 的 Agent 级 + 群级桶
- 调度：`scheduler` 的 cron / interval / window
- 媒体：图片理解走 `llm-gateway` 的视觉模型；表情包本地资源
- UI：插件页面（iframe + postMessage）或 `configSchema` 自动表单

## Project Structure

```text
yanzhi/plugins/
├── world/                 # 世界插件
│   ├── manifest.json
│   ├── world.mbt          # 实体 / 地点 / 动作 / 时间推进
│   ├── loop.mbt           # 60 秒一拍（贴真实时间，Q96）
│   ├── window.mbt         # 窗口调度
│   ├── host.mbt           # 宿主能力适配（memory / scheduler / message）
│   └── ui/                # 世界页（iframe）
├── companion/             # 陪伴插件
│   ├── manifest.json
│   ├── emotion.mbt        # 情绪状态（长期）
│   ├── diary.mbt          # 日记
│   ├── proactive.mbt      # 主动消息请求（频率由核心治理，Q97）
│   └── relationship.mbt   # 关系记忆
├── group/                 # 群聊增强
│   ├── manifest.json
│   ├── trigger.mbt        # 触发判定（可被配置覆盖）
│   ├── culture.mbt        # 群文化（梗 / 黑话 / 表情）
│   ├── member.mbt         # 成员画像（消费 channel-gateway 档案）
│   └── moderation.mbt     # 冷却 / 每小时上限 / 重复抑制 / 白名单
├── media/                 # 媒体
│   ├── manifest.json
│   ├── sticker.mbt        # 表情包
│   ├── vision.mbt         # 图片理解（llm-gateway 视觉）
│   └── voice.mbt          # 语音基础收发
└── preset/                # 研心预设（官方整合包）
    ├── manifest.json
    ├── persona_template/  # AGENTS.md / SOUL.md / USER.md 骨架（不含人格内容，Q81-Q83）
    └── console_pages/     # 控制台页面
```

## 世界插件（Q79）

- 世界定义用文件 + 配置模式编辑：`world.yml`（世界观 / 实体 / 地点 / 动作 / 初始状态）。
- Agent 通过世界工具感知世界并提交行动：
  - `world_status()`：当前世界状态
  - `world_look(entity?)`：看实体 / 地点
  - `world_act(action, target?)`：提交行动
  - `world_say(content)`：在世界里发言
- **60 秒一拍**（Q96）：tick 贴真实时间，不做游戏加速；tick / 窗口 / 行动频率可配置。
- 窗口调度：不同时段不同行为（如夜间安静、白天活动）。
- 世界事件写入 `memory` 的 World 桶，私聊可召回（Q65）。
- 世界页：只读展示 + 简单操作，iframe 嵌入控制台。

## 陪伴插件

- 情绪状态：`emotion.yml` 持久化（心情 / 精力 / 亲密度），长期不随会话重置。
- 日记：每日一条，基于当日记忆与世界事件生成，存 Agent 级记忆。
- 主动消息：插件只**请求**发送（`message.send` 权限），频率 / 免打扰 / 配额由核心统一治理（Q97）。
- 关系维护：关系记忆（称呼 / 偏好 / 重要日期），从对话与记忆提取。

## 群聊增强

- 触发策略：默认规则（@ 必回、关键词、随机参与）+ 可配置覆盖；不在核心硬编码（Q34）。
- 群文化：从群消息学习梗 / 黑话 / 常用表情，存群记忆桶。
- 成员画像：消费 `channel-gateway` 的群成员档案，补充互动统计。
- 防刷屏：冷却、每群每小时上限、重复内容抑制、白名单 / 黑名单 / 免打扰。
- 群管能力做成可选：禁言 / 踢人 / 公告（仅 Milky / OneBot 支持）。

## 媒体插件

- 表情包：本地资源库 + 发送 / 接收映射。
- 图片理解：用户发图 → `llm-gateway` 视觉模型 → 文本描述进上下文。
- 语音：基础收发（不做实时通话，Q69）。
- **不做图像生成**（Q102 明确不做）。

## 研心预设插件（Q91）

- 官方研志整合包的预置内容：四模式 + 五组官方插件 + 默认世界模板 + 渠道适配器 + 控制台页面。
- `AGENTS.md` / `SOUL.md` / `USER.md` 初始为空或只有骨架说明，由用户通过 `boot.md` 对话初始化后自毁。
- **不预置人格**（Q81-Q83）：小研只是研志的默认人格设定名，不是模板内容。

## Boundaries

- **Always：**
  - 插件通过 `plugin-system` 的 manifest + 权限声明
  - 主动消息只请求、不绕过核心治理
  - 世界 / 群记忆按桶隔离，不跨群泄漏
  - 世界定义可编辑、不写死在代码
- **Ask first：**
  - 改变世界模型（实体 / 地点 / 动作结构）
  - 改变触发策略默认值
  - 新增官方插件组
- **Never：**
  - 在插件里重复实现渠道 / 记忆 / 调度 / LLM 客户端
  - 预置人格内容（Q81-Q83）
  - 图像生成 / 浏览器自动化（Q102）

## Testing Strategy

- 世界：实体 / 地点 / 动作状态机单测；60 秒 tick 用假时钟；窗口调度表驱动。
- 陪伴：情绪衰减 / 日记生成 / 主动消息请求（mock 核心）。
- 群聊：触发判定表驱动；防刷屏冷却 / 上限 / 重复抑制。
- 媒体：表情包选择、视觉请求（假 llm-gateway）。
- 预设：manifest 校验、`boot.md` 自毁流程（假文件系统）。
- 不访问真实 QQ / LLM / 世界资源。

## Success Criteria

1. 世界插件：实体 / 地点 / 动作 / 时间推进 / 窗口调度 / 世界页数据全部可用。
2. 世界事件写入 World 记忆桶，私聊召回可看到。
3. 陪伴插件：情绪持久化、日记生成、主动消息请求走核心治理。
4. 群聊插件：触发判定、冷却、每小时上限、重复抑制、白名单生效。
5. 媒体插件：表情包发送、图片理解返回描述。
6. 预设插件：装好后四模式 + 五组插件就绪，`boot.md` 初始化后自毁。
7. 所有插件 manifest 通过 `plugin-system` 校验，权限最小化。
8. 插件页面能在控制台 iframe 中加载（骨架）。

## Out of Scope (Deferred)

- 图像生成（Q102）
- 浏览器自动化（Q102）
- 语音实时通话（Q69 只做基础收发）
- 群管之外的高级群运营功能
- 第三方插件市场（Q102）
