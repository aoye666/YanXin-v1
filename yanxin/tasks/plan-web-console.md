# Plan: web-console — V1

> Spec: `../../../开发说明/SPEC-web-console.md` · 账本：`tasks/todo-web-console.md`

## 目标与边界

本地 Web 控制台：工作台 6 入口 + 配置模式 5 组，REST / SSE / WebSocket + /v1。
只监听 `127.0.0.1`；用户名密码 + 会话 Cookie；所有写操作审计。
**不做**多用户、公开管理 API、前端框架、插件具体页面。

## 阶段划分

### Phase 1：服务骨架与认证

| 任务 | 内容 | 验收 | 规模 |
| --- | --- | --- | --- |
| Task 01 | schema + 管理员账号 / 密码哈希 | 首次生成 admin、PBKDF2 校验 | M |
| Task 02 | 会话 Cookie + 认证中间件 + 登录限流 | 未登录 401、Cookie 解析、限流 | M |
| Task 03 | 路由表 + 安全头 + 统一错误响应 | 路由匹配 / CSP / `{ok,data,error}` | M |

### Phase 2：页面外壳与工作台

| 任务 | 内容 | 验收 | 规模 |
| --- | --- | --- | --- |
| Task 04 | 页面外壳（左侧栏两级导航 + 内嵌静态资源） | 页面能渲染 6+5 菜单 | M |
| Task 05 | 总览 API（消息 / token / 任务统计） | `/api/overview` JSON 形状 | S |
| Task 06 | 对话 API + SSE 聊天流 | 会话列表 / 消息 / 流式事件 | L |
| Task 07 | 任务 API + SSE 任务轨迹 | 任务 CRUD / 轨迹事件 | M |
| Task 08 | 终端 WebSocket | 假 PTY echo 往返 | M |
| Task 09 | 文件 API | 工作区浏览 / 读取 / 写入围栏 | M |
| Task 10 | 记忆 API | 检索 / 编辑 / 删除 | M |
| Task 11 | 定时任务 API | cron / interval / once CRUD | S |

### Phase 3：配置模式 API

| 任务 | 内容 | 验收 | 规模 |
| --- | --- | --- | --- |
| Task 12 | Agent / 人格 / 模式 API | 列表 / 文件读写 / 角色卡 | M |
| Task 13 | 渠道账号 API + 能力矩阵 | 增删改查 / 能力查询 | M |
| Task 14 | AI 网关 Provider / 路由 / MCP API | 配置读写 / 校验 | M |
| Task 15 | 插件 API | 安装 / 启停 / 配置 schema | M |
| Task 16 | 日志 / 审计 / 备份 / 系统 API | 查询 / 导出 / 备份触发 | M |

### Phase 4：向导与验收

| 任务 | 内容 | 验收 | 规模 |
| --- | --- | --- | --- |
| Task 17 | 初始化向导（6 步） | 设密码 → 建 Agent → 渠道 → 世界 | M |
| Task 18 | 集成测试（登录 → overview → 写配置 → 读回） | 真 HTTP server 跑通 | L |
| Task 19 | 连续 10 次不 flake + 文档交接 | 测试稳定 + `docs/web-console.md` | S |

## 风险与缓解

| 风险 | 缓解 |
| --- | --- |
| 页面 API 过多导致测试碎片化 | 统一 `{ok,data,error}` 形状 + 表驱动测试 |
| HTTP server 与同进程 client 的 B1 历史问题 | 集成测试用独立 task group + 手动 accept 模式（llm-gateway 已验证） |
| SSE 连接泄漏 | 订阅登记 / 断开清理测试 |
| 终端 WS 依赖 PTY | 假 PTY（echo）测试，真实 PTY 作为人工验收 |
| 认证绕过 | 中间件统一前置，所有 `/api` `/ws` 强制会话 |
| 前端 XSS | 只用 textContent/createElement，静态资源无外链 |
