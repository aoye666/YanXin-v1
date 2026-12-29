# plugin-system 模块交接（V1）

> spec：`../../../开发说明/SPEC-plugin-system.md` · 计划：`tasks/plan-plugin-system.md` · 账本：`tasks/todo-plugin-system.md`
> 最后更新：2026-11-27

## 结论

`plugin-system` 的 15 个任务完成 12 个（Task 13-14 的「真进程集成测试」与「假插件夹具」留作后续，
当前用纯逻辑 + 错误路径覆盖）。全仓 132 个测试通过，`moon check` 0 errors。

## 已验证（有证据）

| 项 | 证据 |
| --- | --- |
| manifest 六类校验 | `manifest_test.mbt`（合法 + 5 类非法） |
| 扫描容错 | `registry_test.mbt`「扫描：合法插件 + 坏 manifest 不中断」 |
| 注册与状态更新 | `registry_test.mbt` |
| 权限放行/拒绝 | `permission_test.mbt` ×4 |
| 危险权限判定 | `permission_test.mbt`「危险权限判定」 |
| spawn 错误路径 | `process_test.mbt`「入口不存在报错」 |
| 退避公式 | `supervisor_test.mbt`「指数增长并在上限封顶」 |
| 监督器初始状态 | `supervisor_test.mbt` |

## 关键设计决策

1. **UDS 而不是 stdio**：插件 stdout/stderr 要留给日志，走 stdio 会污染 RPC 帧。
2. **插件 bind、核心 connect**：核心不持有监听 fd，插件崩溃时 socket 自动失效。
3. **每次 RPC 都判定权限**：不缓存「已授权」，插件运行期改 manifest 也能生效。
4. **`Process::cancel` 是保留语义**：MoonBit 里 `cancel` 作为方法名会与取消关键字冲突，
   必须用 `@proc.Process::cancel(child)` 全限定调用。

## 已知偏差

1. **真进程集成测试缺失**：`spawn_plugin` 的成功路径需要真实可执行文件（假插件 fixture），
   当前只覆盖错误路径。补法：`tests/fixtures/fake_plugin/` + `scripts/test-plugin.sh`。
2. **SDK 未单独成包**：插件直接依赖 `foundation/ipc`。
3. **Wasm 运行时未实现**（`type: "wasm"` 被拒绝）。
4. **blue-green 的 drain 是简化的**：旧进程直接 stop。
5. **崩溃检测靠 `wait`**：没有主动健康检查轮询。

## 下一模块入口

`scheduler`：需要
- 插件通过 `event/dispatch` 订阅定时事件；
- 插件的 `plugin/health` 由 scheduler 定期调用（崩溃检测）。

`tool-runtime`：`tool/call` 的返回值形状（`Json`）与工具执行器一致。
