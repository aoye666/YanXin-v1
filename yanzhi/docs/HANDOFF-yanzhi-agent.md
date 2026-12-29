# yanzhi-agent 模块交接（V1）

> spec：`../../../开发说明/SPEC-yanzhi-agent.md` · 计划：`../../yanxin/tasks/plan-yanzhi-agent.md` · 账本：`../../yanxin/tasks/todo-yanzhi-agent.md`
> 最后更新：2026-11-30

## 结论

`yanzhi-agent` 的 13 个任务全部完成：包清单模型与校验、安装组装、世界模板、boot.md 生命周期、
渠道配置骨架、`yanzhi install|verify|version` CLI 与端到端测试。
`moon check` 0 errors，`agent` 包 12 个测试通过（连同插件包共 25 个）。

## 已验证（有证据）

| 项 | 证据 |
| --- | --- |
| 版本解析 / 比较 / `>=` 约束 | `agent/package_test.mbt`「版本解析与约束」 |
| 清单解析与校验（版本不满足拒绝） | `agent/package_test.mbt`「清单解析与校验」 |
| 只允许骨架人格（skeletonOnly=false 拒绝） | `agent/package_test.mbt`「只允许骨架人格」 |
| 人格骨架无默认人格文案 | `agent/package_test.mbt`「人格骨架无默认人格」 |
| 渠道骨架无明文密钥 | `agent/package_test.mbt`「渠道骨架无明文密钥」 |
| 世界模板含地点与实体 | `agent/package_test.mbt`「世界模板含地点与实体」 |
| 安装产物完整 + verify 全绿 | `agent/install_test.mbt`「安装生成完整产物并 verify 通过」 |
| 重复安装幂等 + `--force` 覆盖 | `agent/install_test.mbt`「重复安装幂等与 --force」 |
| config.yml 不覆盖已有内容 | `agent/install_test.mbt`「config.yml 不覆盖已有内容」 |
| `--dry-run` 不写文件 | `agent/install_test.mbt`「dry-run 不写文件」 |
| boot.md 自毁 + verify 通过 | `agent/install_test.mbt`「完成后自毁并 verify 通过」 |
| verify 缺文件给具体原因 | `agent/install_test.mbt`「缺文件时报出具体原因」 |
| CLI 实跑 | `yanzhi version --json` / `install --dry-run` / `install` / `verify` 全绿 |

## 关键实现决策

1. **`.boot_done` 标记文件**：`is_initialized` 不能只看「三份文件存在且 boot.md 不存在」——
   安装时刚写完三份骨架就会误判为已初始化。改为 `destroy_boot` 时写 `.boot_done`，
   `should_write_boot = 无 boot.md 且无 .boot_done`。
2. **`persona.skeletonOnly` 是硬校验**：清单里为 false 直接拒绝安装。
3. **config.yml 追加不覆盖**：已有 `channels:` 段落则跳过并记入 `skipped`。
4. **插件目录只写 manifest 标记**：`plugins/<name>/manifest.json`（id / enabled / package），
   真实插件二进制由 `yanxin plugin-system` 加载。
5. **verify 复用 `agent-engine.builtin_modes()`**：确保四模式来自基底而非重复定义。

## 已知偏差

1. **Agent 记录未写入研心数据库**：安装只写文件产物；`agents` 表记录需研心 `yanxin init` 或
   `agent-engine.Agent::create` 在建库后执行（CLI 未串联，因为 `yanzhi` 不直接持研心 DB 连接）。
2. **插件二进制未随包分发**：五组插件当前是 MoonBit 库（`aoye/yanzhi/*`），
   未编译成 sidecar 可执行文件；`plugin-system` 的启动依赖后续打包。
3. **boot.md 的自动执行未接线**：文件与生命周期就绪，Agent 运行时读 boot.md 并触发初始化属
   `agent-engine` 的会话引导流程。
4. **世界模板以 JSON 写入 `world.yml`**：`world` 包 `parse_world` 可直接解析；
   若后续改 YAML，需要 `moonyaml` 解析层。
5. **控制台未展示研志卡片**：`web-console` 的 Agent 页只读 `agents` 表，依赖偏差 1。

## 下一模块 / 下一步

V1 的 12 个模块 SPEC 全部走完。剩余收尾：
1. web-console 的对话发送 / 任务创建接 `agent-engine` 异步循环。
2. `yanzhi` 插件二进制打包 + `plugin-system` 启动编排。
3. llm-gateway 的 4 项遗留（embeddings / 重试限流 / key_lookup / models 路由校验）。
4. 真实 QQ 渠道联调（Milky 协议端）。