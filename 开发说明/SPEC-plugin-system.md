# Spec: plugin-system — V1

> Module id: `plugin-system`
> Repository: `yanxin`
> Status: draft
> 依据：`CAPABILITY-MAP.md`、`SPEC-foundation.md`
> 上游决策：Q100（插件 UI 双轨）、事项十七（native sidecar 热插拔）、Q102（不做 `.so` 内加载）

## Objective

为研心提供**进程边界的热插拔**：插件是独立进程（native sidecar），通过 JSON-RPC 与核心通信。
核心负责 manifest 校验、进程生命周期（启动/停止/重载/崩溃退避）、权限判定与 SDK。

不实现具体的工具/渠道/记忆能力（那些由插件自己实现），只提供**宿主能力**。

### 用户故事

- 作为用户，我装一个插件（解压到 `plugins/<id>/` + 写 manifest），重载后就能用，不用重启核心。
- 作为插件作者，我用 `yanxin` 的 MoonBit SDK 写一个 sidecar，注册工具、订阅事件，不用关心进程管理。
- 作为运维者，插件崩溃不会拖垮核心：核心检测退出、按退避重启、连续失败标记 degraded。
- 作为谨慎的用户，插件只能拿到 manifest 里声明的权限；没声明的能力调用会被拒绝。

## Tech Stack

- MoonBit native（插件编译成独立可执行文件）
- 进程：`foundation/process`（spawn / 等待 / 信号）
- 传输：`foundation/ipc`（JSON-RPC over UDS）
- manifest：JSON
- 权限：manifest 声明 + 核心判定

## Project Structure

```text
yanxin/plugin-system/
├── manifest.mbt       # manifest 解析、校验、版本/平台检查
├── registry.mbt       # 插件注册表（已安装 / 已加载 / degraded）
├── process.mbt        # sidecar 进程：spawn / 停止 / 退避重启
├── rpc.mbt            # JSON-RPC 方法：plugin/init / start / stop / health / event/dispatch / tool/call
├── permission.mbt     # 权限判定（memory.read / message.send / …）
├── host.mbt           # 宿主能力：插件能调用的核心 API（日志、存储、消息）
├── sdk.mbt            # MoonBit 插件 SDK（供插件作者依赖）
└── schema.mbt         # 迁移（plugins 表：安装记录 / 状态 / 版本）
```

## manifest 格式

```json
{
  "id": "yanxin.meme",
  "version": "0.1.0",
  "apiVersion": "1",
  "type": "native",
  "entry": { "linux-x64": "bin/meme" },
  "permissions": ["memory.read", "message.send"],
  "capabilities": ["tool", "event", "ui"],
  "configSchema": { "type": "object", "properties": {} }
}
```

- `id`：全局唯一，建议 `<org>.<name>`。
- `apiVersion`：宿主 API 版本，不兼容时拒绝加载。
- `entry`：按平台指向可执行文件。
- `permissions`：安装时用户确认；核心只授予声明过的能力。
- `capabilities`：`tool` / `event` / `ui`（决定注册哪些 RPC 方法）。
- `configSchema`：JSON Schema，供配置页自动生成表单（Q100 双轨的「简单配置页」）。

## 权限模型

| 权限 | 含义 |
| --- | --- |
| `memory.read` | 读记忆 |
| `memory.write` | 写记忆 |
| `message.send` | 主动发消息（受核心治理） |
| `channel.read` | 读渠道消息 |
| `storage.write` | 写插件存储 |
| `shell.exec` | 执行 shell（危险） |
| `network.http` | 出网（危险） |

**未声明的权限，调用核心 API 时返回 `permission_denied`**。

## 生命周期

```text
         ┌──────────┐
 install │          │ start
────────▶│ inactive │───────▶ starting ──init/start──▶ active
         │          │                                    │
         └──────────┘                                    │ stop
              ▲                                          ▼
              │            uninstall                 stopping
              └──────────────────────────────────────────┘
                        crash → backoff → restart
```

- **重载（blue-green）**：新进程先启动自检，健康后切流量，旧进程 drain 退出。
- **崩溃**：检测退出后按指数退避重启；连续失败 N 次标记 `degraded`（不拖垮主进程）。
- **卸载**：`deregister → stop → 删目录`（原子替换注册表）。

## RPC 方法

| 方向 | 方法 | 说明 |
| --- | --- | --- |
| 核心 → 插件 | `plugin/init` | 传 manifest + 配置 |
| 核心 → 插件 | `plugin/start` | 开始工作 |
| 核心 → 插件 | `plugin/stop` | 优雅停止 |
| 核心 → 插件 | `plugin/health` | 健康检查 |
| 核心 → 插件 | `event/dispatch` | 推送事件 |
| 核心 → 插件 | `tool/call` | 调用插件注册的工具 |
| 插件 → 核心 | `host/log` | 写日志 |
| 插件 → 核心 | `host/storage.get` / `host/storage.set` | 插件存储 |
| 插件 → 核心 | `host/message.send` | 主动发消息（需权限） |
| 插件 → 核心 | `host/memory.recall` / `host/memory.write` | 记忆（需权限） |

## Boundaries

- **Always：**
  - 插件是**独立进程**（崩溃隔离、可热重载）
  - manifest 校验在启动前，失败不 spawn
  - 权限在每次 RPC 调用时判定，不信任插件自报
  - 插件输出走核心日志（带 `plugin_id` 前缀）
- **Ask first：**
  - 改变 manifest schema
  - 改变权限清单
  - 引入 Wasm 运行时（第二版）
- **Never：**
  - 进程内 `dlopen` 加载 `.so`（MoonBit native 不支持导出 `.so`，且多 runtime 会冲突）
  - 插件直接访问核心内存
  - 插件绕过核心发消息

## Testing Strategy

- 单元：manifest 校验（缺字段/版本不兼容/平台不支持/权限拼写）、权限判定。
- 集成：用假插件（可配置延迟/崩溃/工具调用）跑完整生命周期。
- 崩溃恢复：杀插件进程，验证退避重启与 degraded 标记。
- 重载：blue-green 切流量，旧进程 drain。
- 不依赖真实插件二进制（用 `tests/fixtures/fake_plugin`）。

## Success Criteria

1. 装一个插件（manifest + 可执行文件）后 `reload` 能加载，`stop` 能卸载。
2. 插件崩溃后按退避重启，连续失败标记 `degraded` 且不影响核心。
3. 重载是 blue-green：新进程健康后才切流量，旧进程 drain 退出。
4. 未声明权限的 RPC 调用返回 `permission_denied`。
5. manifest 校验：缺字段/版本不兼容/平台不支持都给明确错误。
6. 插件工具可被 `agent-engine` 调用（`tool/call` 往返）。
7. 插件事件可订阅（`event/dispatch` 推送）。
8. 插件 UI 的 `configSchema` 可被 `web-console` 消费（Q100 双轨之一）。

## Out of Scope (Deferred)

- Wasm 组件插件（第二版）
- 在线插件市场（Q102 明确不做）
- 非 MoonBit 插件（Q102，RPC 语言无关但只承诺 MoonBit SDK）
- native `.so` 热加载（Q102，MoonBit 不支持）

## Open Questions

无阻塞项。Wasm 运行时链路（`wasm-tools` + Component Model）预留 `type: "wasm"` 但第一版不实现。
