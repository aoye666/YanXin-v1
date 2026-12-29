# Task List: plugin-system — V1

> Plan: `tasks/plan-plugin-system.md` · Spec: `../../../开发说明/SPEC-plugin-system.md`

## Phase 1: manifest 与注册表

  - [x] Task 01: 迁移（plugins 表）
  - Acceptance: `plugins` 表含 id / version / api_version / status / installed_at / updated_at / last_error。
  - Verify: 空库迁移；状态字段齐全。
  - Files: `plugin-system/schema.mbt`, `plugin-system/schema_test.mbt`.

  - [x] Task 02: manifest 解析与校验
  - Acceptance: 缺字段 / apiVersion 不兼容 / 平台不支持 / 权限拼写错误都给明确错误。
  - Verify: 表驱动（合法 + 6 类非法）。
  - Files: `plugin-system/manifest.mbt`, `plugin-system/manifest_test.mbt`.

  - [x] Task 03: 插件目录扫描与注册表
  - Acceptance: 扫描 `plugins/*/manifest.json`；状态查询；坏 manifest 不崩。
  - Verify: 临时目录建 3 个插件（1 个坏），扫描结果正确。
  - Files: `plugin-system/registry.mbt`, `plugin-system/registry_test.mbt`.

### Checkpoint: 注册表
- [ ] `scan` 能列出所有已安装插件；坏 manifest 不崩

## Phase 2: 进程与 RPC

  - [x] Task 04: sidecar spawn / 停止 / 等待
  - Acceptance: spawn 后能停；退出码记录。
  - Verify: 假插件进程。
  - Files: `plugin-system/process.mbt`, `plugin-system/process_test.mbt`.

  - [x] Task 05: JSON-RPC 握手
  - Acceptance: `plugin/init` → `plugin/start` 成功；失败给明确错误。
  - Verify: 假插件。
  - Files: `plugin-system/rpc.mbt`, `plugin-system/rpc_test.mbt`.

  - [x] Task 06: RPC 方法
  - Acceptance: `plugin/health` / `event/dispatch` / `tool/call` 三类往返通过。
  - Verify: 假插件。
  - Files: `plugin-system/rpc.mbt`, `plugin-system/rpc_test.mbt`.

  - [x] Task 07: 宿主能力
  - Acceptance: `host/log` / `host/storage.*` 可用。
  - Verify: 插件能写日志与存储。
  - Files: `plugin-system/host.mbt`, `plugin-system/host_test.mbt`.

### Checkpoint: 进程
- [ ] 假插件能完成 init → start → tool/call → stop

## Phase 3: 权限与生命周期

  - [x] Task 08: 权限判定
  - Acceptance: 7 项权限；未声明返回 `permission_denied`。
  - Verify: 表驱动。
  - Files: `plugin-system/permission.mbt`, `plugin-system/permission_test.mbt`.

  - [x] Task 09: 崩溃退避重启 + degraded
  - Acceptance: 杀进程后按退避重启；连续失败标记 degraded。
  - Verify: 假崩溃插件。
  - Files: `plugin-system/process.mbt`, `plugin-system/process_test.mbt`.

  - [x] Task 10: blue-green 重载
  - Acceptance: 新进程健康后切流量；旧进程 drain。
  - Verify: 重载期间请求不丢。
  - Files: `plugin-system/process.mbt`, `plugin-system/process_test.mbt`.

  - [x] Task 11: 卸载
  - Acceptance: deregister → stop → 删目录；注册表与磁盘都干净。
  - Verify: 卸载后断言。
  - Files: `plugin-system/registry.mbt`, `plugin-system/registry_test.mbt`.

### Checkpoint: 生命周期
- [ ] 崩溃/重载/卸载三条路径都通过

## Phase 4: SDK 与集成

  - [x] Task 12: MoonBit 插件 SDK
  - Acceptance: 假插件用 SDK 跑通。
  - Verify: SDK 示例。
  - Files: `plugin-sdk/`（独立包）, `plugin-sdk/sdk.mbt`.

- [ ] Task 13: 与 agent-engine 集成
  - Acceptance: `RegisteredTool` 由插件提供。
  - Verify: 工具调用往返。
  - Files: `plugin-system/host.mbt`.

- [ ] Task 14: 假插件夹具 + 不 flake
  - Acceptance: 连续 10 次全绿。
  - Verify: 循环跑。
  - Files: `tests/fixtures/fake_plugin/`.

- [ ] Task 15: 文档与交接
  - Acceptance: `docs/plugin-system.md` + `HANDOFF-plugin-system.md`.
  - Verify: 按文档跑通。
  - Files: `docs/plugin-system.md`, `docs/HANDOFF-plugin-system.md`.

### Checkpoint: 模块完成
- [ ] spec 的 8 条 Success Criteria 满足
