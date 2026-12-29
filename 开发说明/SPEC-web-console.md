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
- 作为用户，我在手机上打开控制台，导航收进侧边抽屉：点「☰」平滑滑入、再点（或点遮罩 / 选中某页）滑出，不占用正文纵向空间。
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
├── shell.mbt         # 页面外壳（HTML/CSS/JS 内嵌，左侧栏 + 二级菜单；移动端侧边抽屉）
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
| 文件 | 数据目录文件管理：浏览 / 预览 / 编辑 / 新建 / 删除（路径围栏） |
| 记忆 | 检索 / 溯源 / 编辑 / 删除 / 整理批次回滚 |
| 定时 | cron / interval / once 任务 CRUD、窗口配置、下次触发 |

### 对话页（聊天界面 + 真·流式）

- 界面为消息气泡流：用户右侧金色、助手左侧深色；底部输入条（Enter 发送、
  Shift+Enter 换行）+ 发送；顶部 Agent / **模型下拉** / 会话对端 + 「新对话」。
- **模型下拉**来自 `GET /api/models`（上游 × 模型拍平），选中后按 provider+model 直连。
- **「新对话」**真的新建会话（`POST /api/chat/stream` 带 `new_session:true`，
  后端 `Session::create_new` 不按 peer 去重）；之后消息带 `session_id` 续聊同一会话。
- 发送走 `POST /api/chat/stream`（SSE）：`delta` 帧逐字追加助手气泡，
  `think` 帧追加思维链，`done` 帧带 session_id / token 统计，`error` 帧显示失败。
  切换页面再回来通过 `GET /api/sessions/messages?id=` 恢复历史。
- 思维链像 DeepSeek 一样**可折叠**：`<details class="think">` + 「已思考（用时 N 秒）」
  摘要，思考时自动展开、开始回答后自动收起，可手动再展开。上游 `reasoning_content`
  / `reasoning` / `reasoning_text`（OpenAI 兼容）、Anthropic `thinking_delta`、
  Gemini `thought` parts、Responses `reasoning_*_text.delta` 均归一为思维链增量。
- 思维链持久化：`messages.reasoning` 列（独立增量迁移 `agent_engine_reasoning`），
  历史恢复时同样渲染可折叠思维链。
- 后端真·流式：`llm-gateway` `chat_stream_cb` 用 `@http.post_stream` 增量读
  上游 SSE（非整包回放），`agent-engine.run_stream` 边读边回调；控制台以
  异步队列把同步回调转成 SSE 写出，每帧 `flush` 保证逐字到达。
- **工具（Agent 真的能动手）**：每轮对话由 `build_agent_tools` 组装工具表，
  顺序是「内置工具 → MCP → A2A」：
  - 内置工具来自 `tool-runtime`：`read_file` / `write_file` / `list_dir` / `search`
    （工作区内文件，Read/Write 风险）、`shell`（一次性命令）、`http_get`（出网），
    后两者为 Dangerous；
  - 沙箱根 = `数据目录/workspace`（`agent_workspace(data_dir)`，首次自动创建），
    文件管理器里就是那个 `workspace/` 目录：**不**直接拿数据目录当根，因为
    `vault.key` 与会话库就在同一层，`read_file`（Read，不拦审批）配一个 Write
    风险的 A2A 工具就能把密钥读出去；
  - 工具调用以 `tool` 帧回传名字，对话气泡上方累积显示「调用工具：a · b · c」。
- **危险工具授权**：对话页头部「允许危险工具」勾选框（默认不勾），勾上后本轮
  `/api/chat/stream` 带 `trust_tools:true`，`ApprovalGate::trust_all()` 放行
  Dangerous 工具；不勾时审批门照旧拦截，工具回包是
  `审批门拦截：该操作需要用户确认（shell），本轮未执行`，模型据此解释而不是瞎猜。

### 配置模式（5 个一级分组 + 二级菜单）

| 分组 | 二级菜单 |
| --- | --- |
| 总览 | 仪表盘、版本与更新 |
| Agent 与人格 | Agent 列表、角色卡与人格文件、模式管理 |
| 连接与模型 | 渠道账号、AI 网关（Provider / 路由）、MCP Server、A2A 远端 Agent |
| 能力 | 插件管理、工具权限、记忆后端 |
| 系统 | 日志与审计、备份与恢复、安全设置、系统设置 |

- 工作台右上角：Agent 切换器 / 配置模式按钮 / 用户菜单。
- 导航分组由 `PageMeta { id, title, group, order }` 声明，未声明分组的第三方页落「其他」不丢。
- 插件复杂页面走 `web-console` 的「插件页面」二级菜单（iframe + postMessage，Q100）；第一版只提供宿主骨架，不实现具体插件页。

### 文件管理器（浏览 / 预览 / 编辑）

- 浏览数据目录：目录优先排序、`目录/文件` 徽标；点目录进入、点文件预览；
  「上级」回退；路径条显示当前相对路径。
- 预览/编辑：文本文件载入编辑区，「保存」写回；「删除」删文件；「关闭」退出编辑。
- 新建：「新建文件」（建空文件并打开）、「新建文件夹」。
- REST：`GET /api/files?path=`（带 is_dir）、`GET /api/files/read?path=`、
  `POST /api/files/write|mkdir|delete`。查询参数做 percent-decode（支持嵌套路径与中文）。
- 安全：所有读写经 `resolve_workspace_path` 路径围栏，禁越界（`../` 拒绝）；
  根目录不可删。

### 上游（账号池）编辑

- 「已配置的上游」每行提供 **编辑 / 重新拉取 / 删除**；重新拉取 = 打开编辑器并自动拉一次模型列表。
- 编辑器：名称只读（改名走新建）、协议、base_url、API Key（留空沿用）、
  **模型映射逐行增删**、**发现模型**（拉 `/models` 后复选框勾选同步映射行）、保存 / 取消。
- 保存时同步修正 `default` 别名：若其候选指向本上游已被删除的模型，改指当前第一个模型。

### MCP 与 A2A 管理面板

「连接与模型」页下半部分是两块能力管理：

- **MCP Servers**：名称 / 传输（stdio、http）/ 命令 / 参数 / URL / 请求头 / 风险等级；
  列表支持「测试」（真连一次拉 tools/list，回显工具名）与删除。写进 `config.yml` 的
  `mcp.servers`，对话时按配置连接并注册成 `mcp.<server>.<tool>` 工具。
- **A2A 远端 Agent**：名称 + base_url；「测试」拉对方 `/.well-known/agent-card.json`
  回显名字/版本/技能数。写进 `a2a.agents`，注册成 `a2a.<name>.send` 工具。
  同卡显示本机 A2A 端点与「显示 A2A token」（`GET /api/a2a/token`）。
- 所有写操作同样走 CSRF + 会话认证；header 值不回显，避免密钥出现在页面上。

### 响应式 / 移动端（侧边抽屉）

- 桌面（>760px）：左侧固定侧边栏（220px）+ 右侧正文，沿用原有布局。
- 移动（≤760px）：侧边栏改为**off-canvas 抽屉**，默认滑出屏外（`translateX(-105%)`），
  不占正文纵向空间；顶栏出现「☰」按钮（`#nav-toggle`）。
  - 点「☰」→ 抽屉平滑滑入（`transform` 过渡 .25s）+ 半透明遮罩（`#scrim`）；
  - 再点「☰」、点遮罩、或选中任一导航项 → 平滑滑出。
  - 抽屉自身可滚动（`overflow-y:auto`），宽度 270px，层级高于遮罩。
- 纯 CSS/原生 JS 实现（`classList.toggle('open'/'on')`），无框架、无外链；
  登录页 / 向导页无侧边栏，相关 JS 以存在性守卫跳过。
- 数据表格移动端改**卡片式**：`renderTable` 同时输出桌面 `<table class="tbl">` 与
  移动 `<div class="cards">`（每行一张 `.row-card`，键值纵向堆叠、长值换行），
  CSS 按断点切换显示，避免宽表撑出横向滚动；桌面仍用表格（卡片容器 `overflow-x:auto` 兜底）。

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
| REST | `GET /api/files?path=` | 数据目录浏览（带 is_dir） |
| REST | `GET /api/files/read?path=` / `POST /api/files/write\|mkdir\|delete` | 文件预览 / 编辑 / 新建 / 删除 |
| REST | `GET /api/logs?level=&module=` | 日志查询 |
| REST | `GET/POST /api/mcp`、`POST /api/mcp/delete|test` | MCP Server 管理 |
| REST | `GET/POST /api/a2a`、`POST /api/a2a/delete|test`、`GET /api/a2a/token` | A2A 远端 Agent 管理 |
| A2A | `GET /.well-known/agent-card.json`、`POST /a2a` | 本机 Agent 的 A2A 端点（见 SPEC-a2a） |
| SSE | `GET /api/events/logs` | 日志实时流 |
| SSE | `GET /api/events/tasks/:id` | 任务轨迹流 |
| SSE | `GET /api/events/chat/:session` | 聊天流式回复 |
| WS | `GET /ws/terminal/:id` | 终端输入输出 |
| SSE | `POST /api/chat/stream` | 对话逐字流式回复（delta / think / tool / notice / done / error 帧；请求体含 `session_id` / `new_session` / `provider` / `model` / `trust_tools`） |
| /v1 | `POST /v1/chat/completions` 等 | 由 `llm-gateway` 提供，console 反代或同进程挂载 |

- 所有写操作要求 `Content-Type: application/json` + CSRF token（`X-CSRF-Token`）。
- 响应统一 `{ok, data?, error?}`。

## 认证与安全

- 首次启动生成管理员账号（用户名 `admin`，密码随机一次性打印到控制台 / 写 `~/.yanxin/initial-admin.txt` 0600）。
- 密码用 PBKDF2-SHA256（复用 `foundation/secrets` 的 KDF），不存明文。
- 会话：`HttpOnly; SameSite=Strict` Cookie，默认 7 天，可在配置模式全部登出。
- 登录限流：同 IP 每分钟 5 次失败后锁定 10 分钟。
- 默认只监听 `127.0.0.1`；远程访问需用户自己反代 + TLS（文档写明）。
- 危险工具（`shell` / `http_get`）默认被审批门拦下；对话页显式勾「允许危险工具」
  才按轮授信（`ApprovalGate::trust_all()`），CLI / 定时任务 / A2A 入口一律不授信。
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
5. 页面外壳能渲染左侧栏两级导航，切换不刷新（PJAX 风格）；移动端侧边抽屉可滑入/滑出。
6. SSE 日志流 / 任务轨迹流可用，断开后服务端无泄漏。
7. WebSocket 终端能创建 / 输入 / 输出 / 关闭。
8. 初始化向导 6 步能走通（含跳过渠道）。
9. 所有写操作在审计日志可查。
10. 静态资源无外链，CSP 生效，前端无 `innerHTML` 拼接。
11. 对话页为聊天界面，发送后助手回复逐字流式呈现，历史可恢复。

## Out of Scope (Deferred)

- 多用户 WebUI 账号体系（Q102，单管理员）
- 公开管理 API / API Token 登录（Q72/Q44）
- 前端框架 / 构建链（第一版原生 JS）
- 插件复杂 UI 的具体页面（只做 iframe 宿主骨架）
- 移动端深度适配（手势、PWA、横屏优化）；基础侧边抽屉已实现（见「响应式 / 移动端」）
