# plugin-system 模块说明（V1）

> 对应 spec：`../../../开发说明/SPEC-plugin-system.md`；计划：`tasks/plan-plugin-system.md`；账本：`tasks/todo-plugin-system.md`。

## 已实现

| 能力 | 位置 | 状态 |
| --- | --- | --- |
| `plugins` 表 | `plugin-system/schema.mbt` | ✅ 状态机 + 权限/能力 + 最近错误 |
| manifest 校验 | `plugin-system/manifest.mbt` | ✅ 六类校验（必填字段 / apiVersion / type / 平台 entry / 权限白名单 / 能力白名单） |
| 扫描与注册表 | `plugin-system/registry.mbt` | ✅ 扫描容错、注册、状态更新、列出、卸载 |
| sidecar 进程 | `plugin-system/process.mbt` | ✅ spawn → 等 socket → 连接；call / stop / is_running / wait |
| JSON-RPC | `plugin-system/rpc.mbt` | ✅ init / start / stop / health / tool.call / event.dispatch + boot 组合 |
| 权限判定 | `plugin-system/permission.mbt` | ✅ 7 项白名单、危险权限、每次调用都判定 |
| 崩溃退避 | `plugin-system/supervisor.mbt` | ✅ 指数退避、连续失败标记 degraded、blue-green 重载 |

## 架构

```text
┌──────────────┐  UDS (JSON-RPC, newline-delimited)  ┌──────────────┐
│   核心        │◀───────────────────────────────────▶│ 插件 sidecar │
│ plugin-system │   plugin/init · start · stop        │  独立进程     │
│               │   plugin/health · tool/call          │  （可执行文件）│
│               │   event/dispatch                     │              │
└──────────────┘                                      └──────────────┘
```

**为什么不用 stdio**：插件进程的 stdout/stderr 要留给日志，走 stdio 会污染 RPC 帧。

**谁 bind**：插件 bind（`--ipc <socket>`），核心 connect。这样核心不持有监听 fd，
插件崩溃时 socket 文件自动失效，重连语义清晰。

## manifest

```json
{
  "id": "yanxin.meme",
  "version": "0.1.0",
  "apiVersion": "1",
  "type": "native",
  "entry": { "linux-x64": "bin/meme" },
  "permissions": ["memory.read", "message.send"],
  "capabilities": ["tool", "event", "ui"],
  "configSchema": {}
}
```

校验项：
1. 必填字段：`id` / `version` / `apiVersion` / `type` / `entry`
2. `apiVersion` 必须等于宿主版本（`1`）
3. `type` 第一版只支持 `native`
4. `entry` 必须能按当前平台解析（`YANXIN_PLATFORM`，默认 `linux-x64`）
5. `permissions` 必须在 7 项白名单里
6. `capabilities` 必须在 `tool` / `event` / `ui` 里

## 权限

| 权限 | 含义 | 危险 |
| --- | --- | --- |
| `memory.read` | 读记忆 | |
| `memory.write` | 写记忆 | |
| `message.send` | 主动发消息（受核心治理） | |
| `channel.read` | 读渠道消息 | |
| `storage.write` | 写插件存储 | |
| `shell.exec` | 执行 shell | ⚠️ |
| `network.http` | 出网 | ⚠️ |

**未声明的权限，调用核心 API 时返回 `permission_denied`**。每次 RPC 都判定，不缓存。

## 生命周期

```text
inactive ──start──▶ starting ──init/start──▶ active
                                              │
                              crash ──────────┤
                                │             │ stop
                                ▼             ▼
                            degraded       stopping
                                │
                     连续失败 N 次 → 停止重启（不拖垮主进程）
```

- **崩溃退避**：`500ms × 2^n`，封顶 30s；连续失败 `max_restarts`（默认 5）次标记 `degraded`。
- **blue-green 重载**：新进程先启动 + 健康检查，健康后停旧进程；新进程失败时**保留旧进程**。

## 与其它模块

- 对 `agent-engine`：`tool/call` 的返回值可直接作为 `RegisteredTool` 的结果。
- 对 `memory`：插件通过 `host/memory.*` 访问，需 `memory.read` / `memory.write`。
- 对 `web-console`：`configSchema` 直接给前端生成表单。

## 已知偏差

1. **SDK 未单独发布**：第一版插件直接依赖 `foundation/ipc` 写 sidecar（`plugin-system` 的 `moon.pkg` 已导出所需 API）。
   独立 `plugin-sdk` 包留到插件生态成型后。
2. **Wasm 运行时未实现**：`type: "wasm"` 会被拒绝（第一版只支持 native）。
3. **blue-green 的「drain」是简化的**：旧进程直接 `stop`，没有「等在途请求处理完」的 drain 窗口。
4. **崩溃检测靠 `wait`**：没有主动健康检查轮询（`plugin/health` 只在重载时调用）。
