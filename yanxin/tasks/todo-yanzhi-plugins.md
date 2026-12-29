# Task List: yanzhi-plugins — V1

> Plan: `tasks/plan-yanzhi-plugins.md` · Spec: `../../../开发说明/SPEC-yanzhi-plugins.md`

## Phase 1: 世界插件

- [x] Task 01: 世界数据模型（实体 / 地点 / 动作 / 状态）
- [x] Task 02: `world.yml` 加载与保存（`parse_world` + 默认模板）
- [x] Task 03: 60 秒 tick + 窗口调度
- [x] Task 04: 世界工具（status / look / act / say）
- [x] Task 05: 世界事件写 World 记忆桶
- [x] Task 06: 世界页数据 API（`page_data`）

## Phase 2: 陪伴插件

- [x] Task 07: 情绪状态（持久化 / 衰减）
- [x] Task 08: 日记生成
- [x] Task 09: 主动消息请求（核心治理接口）
- [x] Task 10: 关系记忆（称呼 / 偏好 / 日期）

## Phase 3: 群聊增强

- [x] Task 11: 触发判定（默认规则 + 覆盖）
- [x] Task 12: 群文化 & 成员画像
- [x] Task 13: 防刷屏（冷却 / 每小时上限 / 重复抑制 / 白名单）

## Phase 4: 媒体与预设

- [x] Task 14: 表情包（本地资源 + 发送映射）
- [x] Task 15: 图片理解（llm-gateway 视觉请求构造）
- [x] Task 16: 语音基础收发（元数据）
- [x] Task 17: 研心预设（manifest / 骨架 / boot.md 自毁）
- [x] Task 18: 文档 / 交接 / 不 flake
