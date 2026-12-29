# Plan: plugin-system — V1

> Spec: `../../../开发说明/SPEC-plugin-system.md` · 账本：`tasks/todo-plugin-system.md`

## 目标与边界

把插件做成**进程边界的热插拔**：manifest 校验 → sidecar spawn → JSON-RPC 握手 → 权限判定 → 崩溃退避。
**不做** Wasm 运行时、在线市场、非 MoonBit 插件、`.so` 内加载。

## 阶段划分

### Phase 1：manifest 与注册表

| 任务 | 内容 | 验收 | 规模 |
| --- | --- | --- | --- |
| Task 01 | 迁移：`plugins` 表（id / version / api_version / status / installed_at / updated_at / last_error） | 空库迁移；状态机字段齐全 | S |
| Task 02 | manifest 解析与校验 | 缺字段/版本不兼容/平台不支持/权限拼写错误都给明确错误 | M |
| Task 03 | 插件目录扫描与注册表 | 扫描 `plugins/*/manifest.json`；状态查询 | M |

**Checkpoint**：`scan` 能列出所有已安装插件；坏 manifest 不崩。

### Phase 2：进程与 RPC

| 任务 | 内容 | 验收 | 规模 |
| --- | --- | --- | --- |
| Task 04 | sidecar spawn / 停止 / 等待 | spawn 后能停；退出码记录 | M |
| Task 05 | JSON-RPC 握手（`plugin/init` → `plugin/start`） | 握手失败给明确错误 | M |
| Task 06 | RPC 方法：`plugin/health` / `event/dispatch` / `tool/call` | 三类往返通过 | M |
| Task 07 | 宿主能力：`host/log` / `host/storage.*` | 插件可写日志与存储 | M |

**Checkpoint**：假插件能完成 init → start → tool/call → stop。

### Phase 3：权限与生命周期

| 任务 | 内容 | 验收 | 规模 |
| --- | --- | --- | --- |
| Task 08 | 权限判定（7 项） | 未声明权限返回 `permission_denied` | M |
| Task 09 | 崩溃退避重启 + degraded | 杀进程后按退避重启；连续失败标记 degraded | M |
| Task 10 | blue-green 重载 | 新进程健康后切流量，旧进程 drain | L |
| Task 11 | 卸载（deregister → stop → 删目录） | 卸载后注册表与磁盘都干净 | M |

**Checkpoint**：崩溃/重载/卸载三条路径都通过。

### Phase 4：SDK 与集成

| 任务 | 内容 | 验收 | 规模 |
| --- | --- | --- | --- |
| Task 12 | MoonBit 插件 SDK（`plugin-sdk` 包） | 假插件用 SDK 跑通 | M |
| Task 13 | 与 `agent-engine` 集成（工具注册） | `RegisteredTool` 由插件提供 | M |
| Task 14 | 假插件夹具 + 不 flake | 连续 10 次全绿 | M |
| Task 15 | 文档与交接 | `docs/plugin-system.md` + `HANDOFF-plugin-system.md` | S |

**Checkpoint**：spec 的 8 条 Success Criteria 全部满足。

## 风险与缓解

| 风险 | 缓解 |
| --- | --- |
| sidecar 进程泄漏 | 每个插件进程随 task group 取消；启动前清理残留 pid |
| RPC 死锁 | 单连接串行 + 超时；长任务用事件推送 |
| 权限绕过 | 每次 RPC 调用都判定，不缓存「已授权」 |
| blue-green 切流量期间消息丢失 | 旧进程 drain 期间继续收事件，切完再停 |

## 与其它模块的契约

- 对 `agent-engine`：`RegisteredTool` 的 handler 可以是「RPC 调用插件」的闭包。
- 对 `web-console`：`configSchema` 直接给前端生成表单；插件 UI 页面走 iframe（Q100）。
- 对 `memory`：插件通过 `host/memory.*` 访问，需 `memory.read` / `memory.write` 权限。
