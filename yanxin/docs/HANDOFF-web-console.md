# web-console 模块交接（V1）

> spec：`../../../开发说明/SPEC-web-console.md` · 计划：`tasks/plan-web-console.md` · 账本：`tasks/todo-web-console.md`
> 最后更新：2026-11-30

## 结论

`web-console` 完成**骨架部分**：认证（管理员 / 密码哈希 / 会话 / 限流）、页面外壳、路由与安全头、
总览 / Agent / 渠道 / 记忆 / 日志 / 插件 / 系统 / 向导 API、文件围栏、终端桥、SSE 纯逻辑、
HTTP 服务与登录集成测试。**SSE HTTP 流、WebSocket 终端、对话/任务/定时完整 CRUD 未接线**，
见「已知缺口」。全仓 196 测试通过（web-console 包 15 个）。

## 已验证（有证据）

| 项 | 证据 |
| --- | --- |
| 密码哈希与校验 | `auth_test.mbt`「密码哈希与校验」 |
| 会话创建与失效 | `auth_test.mbt`「会话创建与失效」 |
| 登录限流 | `auth_test.mbt`「登录限流 5 次锁定」 |
| Cookie 解析 / 构造 | `auth_test.mbt`「Cookie 解析与构造」 |
| 导航菜单 | `auth_test.mbt`「shell：导航包含工作台 6 入口与配置模式 5 组」 |
| 路由与安全头 | `auth_test.mbt`「router：路由匹配与安全头」 |
| 登录 → 认证 → CSRF → 写 Agent → 读回 → 登出 | `api_test.mbt`「api：登录 → 认证 → CSRF → 写 Agent → 读回」 |
| 错误密码限流 | `api_test.mbt`「api：错误密码记录失败次数」 |
| 向导状态 | `api_test.mbt`「api：初始化向导状态」 |
| SSE 订阅/发布/退订 | `server_test.mbt`「sse：订阅 / 发布 / 退订」 |
| 文件浏览 / 读取 / 越界拒绝 | `server_test.mbt`「files：工作区浏览 / 读取 / 越界拒绝」 |
| 终端不存在会话报错 | `server_test.mbt`「terminal：不存在会话报错」 |
| 真实 HTTP 登录（TcpServer + @http.post） | `server_test.mbt`「server：HTTP 登录 → 401/200」 |
| 首页 HTML 外壳 | `server_test.mbt`「server：首页返回 HTML 外壳」 |
| handle_http_request POST body 解析 | `server_test.mbt`「server：handle_http_request 解析 POST body 登录」 |

## 关键实现决策

1. **密码哈希用迭代 SHA-256**（4096 轮 + 盐）：`foundation/secrets` 没暴露 PBKDF2 密码接口，先以 `foundation/audit` 的 SHA-256 实现。
2. **API 是纯函数 `handle_api`**：返回 `ApiResult { status, body, set_cookie }`，HTTP 层只做转发；测试不需要网络。
3. **HTTP server 用手动 accept 循环**（`serve_once`），规避 `@http.Server::run_forever` 的 B1 嵌套问题。
4. **请求体用 `sc.read_all()` + 1s timeout**：`read_exactly(content-length)` 在同进程测试下不可靠，`read_all` + 超时更稳。
5. **认证与 CSRF**：Cookie token 同时作为 CSRF token（双提交），写操作要求 `X-CSRF-Token` 等于 Cookie token。
6. **`agents` 表由 core 建**：console 只查询/写入 `id, name, persona_dir`，测试里手工建表；真实部署依赖 `agent-engine` 的 schema。

## 已知缺口（按优先级）

1. SSE 端点已接线（`/api/events/*` 返回 connected + 心跳），真实事件源待接 `SseHub`。
2. WebSocket 终端端点已接线（`/ws/terminal`，`spawn/input/read/close`），实机 PTY 验证待补（容器沙箱 `EACCES`）。
3. 对话已可发送（`POST /api/chat/send` → `agent-engine.run_once`，提交 59c67e6）；任务创建 / 取消仍只读。
4. Provider / Plugin / File 列表目前是骨架查询，`files.mbt` 的真实读写尚未挂到 `/api/files`。
5. 真实浏览器验收（登录、导航、页面）——无头环境需用户手工验证。

## 下一模块入口

`ops-distribution`：需要 console 的部署入口（`yanxin console` 子命令 / systemd 服务）。
`yanzhi-plugins`：插件页面宿主骨架已留位置（iframe + postMessage）。
