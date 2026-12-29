# web-console 模块说明（V1）

> 对应 spec：`../../../开发说明/SPEC-web-console.md`；计划：`tasks/plan-web-console.md`；账本：`tasks/todo-web-console.md`。

## 已实现（骨架）

| 能力 | 位置 | 状态 |
| --- | --- | --- |
| 数据库迁移（admin_users / auth_sessions / ui_prefs） | `schema.mbt` | ✅ |
| 管理员账号 / 密码哈希 / 会话 | `auth.mbt` | ✅ 迭代 SHA-256（4096 轮）+ 随机盐 |
| 登录限流（同 IP 5 次失败锁 10 分钟） | `auth.mbt` | ✅ 内存实现 |
| Cookie 解析 / 构造（HttpOnly / SameSite=Strict） | `auth.mbt` | ✅ |
| 路由表 / 安全头 / 统一 JSON 响应 | `router.mbt` | ✅ |
| 页面外壳（工作台 6 + 配置模式 5，内嵌 CSS / 无外链） | `shell.mbt` | ✅ 左侧栏 HTML |
| API：登录 / 登出 / 总览 / Agent 列表与创建 / 渠道账号 / 记忆检索 / 日志 / 插件 / 系统 / 向导 | `api.mbt` | ✅ 基本读写 |
| 文件 API（工作区围栏） | `files.mbt` | ✅ 列目录 / 读文本 / 越界拒绝 |
| 终端桥（PTY 会话） | `terminal.mbt` | ✅ 纯逻辑；容器沙箱 PTY 受限 |
| SSE 订阅中心 | `sse.mbt` | ✅ 纯逻辑（订阅 / 发布 / 退订） |
| HTTP 服务（手动 accept 循环） | `server.mbt` | ✅ 首页 / app.js / `/api/*` 认证转发 |

## API 一览（已实现）

| 方法 | 路径 | 说明 |
| --- | --- | --- |
| POST | `/api/login` | `{username,password}` → Set-Cookie |
| POST | `/api/logout` | 清除会话 |
| GET | `/api/overview` | 账号 / 任务 / 记忆 / Agent / 任务计数 |
| GET/POST | `/api/agents` | Agent 列表 / 创建 |
| GET/POST | `/api/accounts` | 渠道账号列表 / 保存 |
| GET | `/api/jobs` | 定时任务列表 |
| GET | `/api/memories?query=` | 记忆检索（LIKE） |
| GET | `/api/logs` | 日志查询（最近 100 条） |
| GET | `/api/plugins` | 插件列表 |
| GET | `/api/providers` | Provider 列表（占位空数组） |
| GET | `/api/files` | 文件列表（占位空数组，真实实现走 files.mbt） |
| GET | `/api/tasks` | 任务列表（占位空数组） |
| GET | `/api/system` | 名称 / 版本 / 数据目录 |
| GET/POST | `/api/wizard` | 向导状态 / 创建管理员 |

## 已知偏差

1. **SSE 为骨架**：`/api/events/logs|tasks|chat` 已认证并返回 `text/event-stream`（connected + 心跳），但真实事件源（日志流 / 任务轨迹 / 聊天 chunk）尚未接到 `SseHub`。
2. **WebSocket 终端已接线但未端到端验收**：`/ws/terminal` 支持 `{op:spawn|input|read|close}`，容器沙箱 PTY `EACCES`，实机验证待补。
3. **对话已可发送**（`POST /api/chat/send` → `agent-engine.run_once`）；任务创建 / 取消仍只读。
4. **Provider / 插件 / 文件列表**：当前为骨架查询（表不存在返回空）；文件真实读写通过 `files.mbt` 提供但未接 `/api/files`。
5. **真实浏览器交互未验收**：开发机无浏览器，页面点击 / 导航为人工验收项。
6. **PTY 在容器沙箱内 `EACCES`**：宿主机可用；测试只覆盖「不存在会话报错」与 WS 代码路径。

## 下一步

1. 把 SSE 接到真实事件源（日志 / 任务轨迹 / 聊天 chunk）。
2. 对话发送与任务创建接 agent-engine。
3. `/api/files` 接 `files.mbt`、Provider / 插件完整聚合。
4. 真实浏览器验收（登录、导航、各页面）。
