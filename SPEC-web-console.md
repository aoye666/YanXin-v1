# Spec: web-console — V1

> Module id: `web-console`
> Repository: `yanxin`
> Status: draft
> 依据：`CAPABILITY-MAP.md`、`SPEC-foundation.md`、`SPEC-agent-engine.md`、`SPEC-llm-gateway.md`、`SPEC-memory.md`、`SPEC-plugin-system.md`、`SPEC-tool-runtime.md`、`SPEC-channel-gateway.md`
> 上游决策：Q26/Q27（工作台 + 配置模式）、Q44（用户名密码 + 会话 Cookie）、Q70/Q71（配置页面与导航）、Q72（REST/SSE/WebSocket + /v1）、Q100（插件 UI 双轨）

## Objective

为研心提供**本地 Web 控制台**：工作台用于干活（对话、任务、终端、文件、记忆、定时），
配置模式用于管理（总览、Agent 与人格、连接与模型、能力、系统）。
一个 `yanxin-console` 进程，REST `/api` + SSE + WebSocket + 复用 `llm-gateway` 的 `/v1`。

**默认只监听 `127.0.0.1`**；管理员用户名 + 密码 + 会话 Cookie；第一版不开放公开管理 API。

### 用户故事

- 作为用户，我打开 `http://127.0.0.1:<port>` 登录后看到工作台，左侧可切「对话 / 任务 / 终端 / 文件 / 记忆 / 定时」。
- 作为用户，我在配置模式里改 Agent 人格文件、渠道账号、模型路由、插件、备份，全部即时生效。
- 作为用户，我第一次启动时走初始化向导：设管理员密码 → 建 Agent → 绑渠道 → 选世界。
- 作为用户，我在浏览器里点「终端」就能开一个 PTY 会话，输入命令看输出。
- 作为运维者，所有管理写操作进审计日志；登录失败限流；Cookie 只 HttpOnly。

## Tech Stack

- MoonBit native：HTTP server（`moonbitlang/async/http`）、SSE、WebSocket（`moonbitlang/async/websocket`）
- 前端：原生 HTML / CSS / JS（无外链、无框架），服务端内嵌静态资源
- 数据：`foundation/storage`（管理员账号 / 认证会话 / 页面偏好）
- 安全：`foundation/audit`（管理操作审计）、`foundation/secrets`（密码哈希）
- 进程：`yanxin console` 子命令，独立 systemd 服务（`yanxin-console`）

## Project Structure

```text
yanxin/web-console/
├── server.mbt        # HTTP 路由 / 中间件（认证、CSRF、限流、安全头）
├── auth.mbt          # 管理员账号、密码 PBKDF2 哈希、会话 Cookie
├── schema.mbt        # 迁移（admin_users / auth_sessions / ui_prefs）
├── shell.mbt         # 页面外壳（HTML/CSS/JS 内嵌，左侧栏 + 二级菜单）
├── api_workbench.mbt # 对话 / 任务 / 终端 / 文件 / 记忆 / 定时 API
├── api_config.mbt    # Agent / 人格 / 渠道 / 模型 / 插件 / 备份 / 系统 API
├── api_overview.mbt  # 总览统计（消息、token、任务、世界状态）
├── sse.mbt           # 日志 / 任务轨迹 / 聊天流 SSE
├── terminal_ws.mbt   # 终端 WebSocket（接 tool-runtime TerminalManager）
├── wizard.mbt        # 初始化向导（管理员 → Agent → 渠道 → 世界）
└── static/           # 内嵌静态资源（shell.html / app.css / app.js）
```

## 页面结构（Q70/Q71）

### 工作台（6 个一级入口）

| 入口 | 主要能力 |
| --- | --- |
| 对话 | 会话列表、消息流、流式回复、附件、模式切换 |
| 任务 | 任务列表、状态、运行记录、产物、取消/恢复 |
| 终端 | PTY 会话创建 / 输入 / 输出（WebSocket） |
| 文件 | Agent 工作区浏览 / 上传 / 下载 / 编辑 |
| 记忆 | 检索 / 溯源 / 编辑 / 删除 / 整理批次回滚 |
| 定时 | cron / interval / once 任务 CRUD、窗口配置、下次触发 |

### 配置模式（5 个一级分组 + 二级菜单）

| 分组 | 二级菜单 |
| --- | --- |
| 总览 | 仪表盘、版本与更新 |
| Agent 与人格 | Agent 列表、角色卡与人格文件、模式管理 |
| 连接与模型 | 渠道账号、AI 网关（Provider / 路由）、MCP Server |
| 能力 | 插件管理、工具权限、记忆后端 |
| 系统 | 日志与审计、备份与恢复、安全设置、系统设置 |

- 工作台右上角：Agent 切换器 / 配置模式按钮 / 用户菜单。
- 导航分组由 `PageMeta { id, title, group, order }` 声明，未声明分组的第三方页落「其他」不丢。
- 插件复杂页面走 `web-console` 的「插件页面」二级菜单（iframe + postMessage，Q100）；第一版只提供宿主骨架，不实现具体插件页。

## API 形态（Q72）

| 类型 | 路径 | 说明 |
| --- | --- | --- |
| REST | `GET /api/overview` | 仪表盘统计 |
| REST | `GET/POST /api/agents` … | Agent CRUD / 人格文件读写 |
| REST | `GET/POST /api/accounts` | 渠道账号（channel-gateway 注册表） |
| REST | `GET/POST /api/providers` | AI 网关 Provider / 路由 |
| REST | `GET/POST /api/plugins` | 插件安装 / 启停 / 配置 |
| REST | `GET/POST /api/memories` | 记忆检索 / 编辑 / 删除 |
| REST | `GET/POST /api/jobs` | 定时任务 |
| REST | `GET /api/files?path=` | 工作区文件浏览 / 读取 |
| REST | `GET /api/logs?level=&module=` | 日志查询 |
| SSE | `GET /api/events/logs` | 日志实时流 |
| SSE | `GET /api/events/tasks/:id` | 任务轨迹流 |
| SSE | `GET /api/events/chat/:session` | 聊天流式回复 |
| WS | `GET /ws/terminal/:id` | 终端输入输出 |
| /v1 | `POST /v1/chat/completions` 等 | 由 `llm-gateway` 提供，console 反代或同进程挂载 |

- 所有写操作要求 `Content-Type: application/json` + CSRF token（`X-CSRF-Token`）。
- 响应统一 `{ok, data?, error?}`。

## 认证与安全

- 首次启动生成管理员账号（用户名 `admin`，密码随机一次性打印到控制台 / 写 `~/.yanxin/initial-admin.txt` 0600）。
- 密码用 PBKDF2-SHA256（复用 `foundation/secrets` 的 KDF），不存明文。
- 会话：`HttpOnly; SameSite=Strict` Cookie，默认 7 天，可在配置模式全部登出。
- 登录限流：同 IP 每分钟 5 次失败后锁定 10 分钟。
- 默认只监听 `127.0.0.1`；远程访问需用户自己反代 + TLS（文档写明）。
- 安全头：CSP 禁止内联脚本（除 nonce）、X-Frame-Options DENY（插件 iframe 例外）、X-Content-Type-Options。
- 前端只用 `textContent` / `createElement`，禁止 `innerHTML`（沿用旧研心 console 的 XSS 纪律）。

## 初始化向导（wizard.mbt）

1. 设置管理员密码（首次）。
2. 创建第一个 Agent（空白起点，生成 `boot.md`，进入对话式初始化）。
3. 选择是否安装「研志」官方整合包（Q91）。
4. 配置通信渠道（可跳过，Q92）。
5. 选择世界模板（默认世界或空白）。
6. 完成 → 进入工作台。

## Boundaries

- **Always：**
  - 只监听 `127.0.0.1`（除非用户显式改配置）
  - 所有 `/api` 与 `/ws` 先过认证
  - 写操作进审计日志
  - 静态资源内嵌、无外链、无 CDN
  - 前端 XSS 防护：只用 safe DOM API
- **Ask first：**
  - 新增页面 / 改变导航结构
  - 改变认证方式
  - 引入前端框架或构建链
- **Never：**
  - 提供公开管理 API（Q72）
  - 把 token 登录作为 WebUI 认证方式（Q44）
  - 在页面里渲染未经转义的用户内容

## Testing Strategy

- 单元：路由匹配 / 认证中间件（未登录 401、Cookie 解析、CSRF 拒绝）。
- 单元：密码哈希与校验、会话过期。
- 单元：各页面 API 的 JSON 形状（用假 DB / 假模块）。
- 集成：起真实 HTTP server（127.0.0.1 随机端口），用内置 client 跑「登录 → 取 overview → 写配置 → 读回」。
- SSE：订阅后能收到事件、断开能清理。
- WS 终端：假 PTY（echo）往返。
- 不依赖浏览器（无头环境）；真实浏览器交互列为人工验收。

## Success Criteria

1. 首次启动能生成管理员账号，登录成功返回会话 Cookie。
2. 未登录访问 `/api/*` 返回 401；登录失败限流生效。
3. 工作台 6 个入口的 API 全部可用（对话/任务/终端/文件/记忆/定时）。
4. 配置模式 5 组页面的 API 全部可用。
5. 页面外壳能渲染左侧栏两级导航，切换不刷新（PJAX 风格）。
6. SSE 日志流 / 任务轨迹流可用，断开后服务端无泄漏。
7. WebSocket 终端能创建 / 输入 / 输出 / 关闭。
8. 初始化向导 6 步能走通（含跳过渠道）。
9. 所有写操作在审计日志可查。
10. 静态资源无外链，CSP 生效，前端无 `innerHTML` 拼接。

## Out of Scope (Deferred)

- 多用户 WebUI 账号体系（Q102，单管理员）
- 公开管理 API / API Token 登录（Q72/Q44）
- 前端框架 / 构建链（第一版原生 JS）
- 插件复杂 UI 的具体页面（只做 iframe 宿主骨架）
- 移动端适配（先桌面）
