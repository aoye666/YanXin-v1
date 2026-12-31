# 更新日志

## 2026-12-31

### `8c9a40e` — 循环轮数上限 120、默认模型走 default 别名

- `agent-engine/loop.mbt`：`LoopConfig::new` 的 `max_turns` 默认从 8 提到 120；多轮工具任务（拉网页、装 skill）不再 8 轮耗尽后被对话层折成 `agent_loop_failed`。新增 `AgentLoopError::message`。
- `web-console/chat.mbt`：`send_message` / `stream_message` 捕获 `AgentLoopError` 时把原因拼进错误（`agent_loop_failed：…`），不再只剩统一的 `agent_loop_failed` 错误码。
- `web-console/channels.mbt`：`pick_default_model` 优先 `models.default` 别名里第一个真实存在的候选（provider + model 都在配置），否则回退到第一个上游的第一个模型；`/status`、`/models` 与渠道默认模型都跟 default 别名一致。
- 测试：`observe_test.mbt` 断言默认最大轮数为 120；`commands_test.mbt` 新增 `pick_default_model` 别名优先与失效回退用例。`moon check` 0 errors；`moon test yanxin/agent-engine --release` 54/54；`moon test yanxin/web-console --release` 103/103（全包偶发失败与 `server_test` 卡住是已知旧现象，重跑通过）。
- 部署：试验机重建（`moon build --target native --release`）后新目录 `/opt/yanxin-v1/8c9a40e`，切 `current` 并重启 `yanxin-v1`；验证 `/api/chat/send` 默认模型调用为 `aoye/shusheng/deepseek-v4.1-flash-1214`（`llm_usage` ok）、QQ 渠道 READY。未推远端（用户要求先不推），分支 `fix/agent-loop-turns-and-default-model`。

## 2026-12-30

### `d86a908` — QQ 回复 token 过期自动刷新

- QQ 官方 WebSocket 长连接只在建连时取一次 access token（有效期约 2 小时），过期后心跳照常但被动回复一律 401（日志 `AccessToken无效或过期`）。`channels.mbt` 改为连接级 `QqTokenBox` 共享 token：回复遇 401 时重新取 token 写回并重试一次，`qq_read_loop` 的 op 2/op 6 也读最新值。
- `commands_test.mbt` 的 QQ 入口测试补 401 场景断言：旧 token 401 → 刷新端点 → 新 token 重试 200。
- 验证：`moon check` 0 errors；`moon test yanxin/web-console --release` 102/102 通过；试验机重建部署并重启，通道重新 READY。
- 备注：本地 `moon test` 全包偶发卡在 `server_test.mb`（单跑 13/13、重跑全包通过），非本改动。

### `d862dc4` — 贡献者协议与 CI

- 新增 `CONTRIBUTING.md` 与 `DCO.txt`：采用 DCO 1.1，每个 commit 用 `git commit -s` 签署 `Signed-off-by`，不要求 CLA；写明贡献规范、代码风格、测试基准与提交步骤。
- 新增 `.github/workflows/ci.yml`：PR 检查每个非合并提交的 DCO 签署；PR 与推送到 `main` 运行 `moon check`、`moon build --target native --release` 与 `moon test --release`。
- 新增 `.github/scripts/check-dco.sh` 与 `.github/pull_request_template.md`；README 参与段落同步更新。
- 验证：`moon check` 0 errors；DCO 脚本通过通过/缺签名/邮箱不一致用例；工作流 YAML 语法校验通过。

### `c790746` — 同步 CI 测试基线

- README「当前状态」与 CONTRIBUTING「测试基准」改为 CI 全量 `moon test --release` **578/578 通过**（2026-12-30）；本地逐包串行命令保留。
- 验证：GitHub Actions 全量测试 578/578 通过。

### `3f64859` — CI 测试修复

- 插件夹具查找补模块根相对路径（`cwd + "/plugin-system/..."`），去掉本机绝对路径；`spawn_plugin` 在 socket 出现后重试连接直到 5s 超时，避免 `exists` 到 `listen` 的竞态；CI 测试步骤用 `runner.temp` 作为 `YANXIN_TEST_EXEC_ROOT`。
- 验证：`moon check` 0 errors；本地 DCO/YAML 校验通过；全量测试由 CI 验证。

### `0584560` — CI 依赖索引修复

- 工作流在 `moon check` 前增加 `moon update`，刷新依赖索引后再解析依赖；README 同步说明。
- 验证：本地 `moon check` 0 errors；DCO、YAML 与脚本校验通过。

### 规格对齐 Wave 4（13 份 SPEC 剩余项收敛）

- **channel-gateway**：`ChannelAdapter` trait 与 `WsChannelAdapter`、`WriteQueue` 动作下行分派、心跳与 op 6 续连、能力矩阵落库与合并/部分支持判定、默认连续 3 次失败降级、三协议图片/文件段。
- **plugin-system / tool-runtime**：`PluginSdk`、事件订阅与推送、插件工具注册、`configSchema` 落库与表单校验、Python3 假插件生命周期夹具；MCP SSE 传输、`execute_gated`（ApprovalGate + 沙箱校验）、按 token 截断、工具级审计接线。
- **web-console**：系统/安全设置与备份恢复、插件 iframe + postMessage 宿主、`PageMeta` 与「其他」兜底、任务恢复与产物、附件上传与模式切换、CSP nonce、`console` 可见性下拉；对话结束记忆写回接线与 `send_message` 工具审计接线。
- **yanzhi**：插件页面元数据与静态资源、群成员画像/群文化学习、日记/主动消息/关系记忆、研心预设整合打包、世界模板与渠道骨架拆分。
- **foundation / scheduler**：子进程崩溃重启结构化日志、`serve` 注入 `--data-dir`、示例配置去除写死路径；S4 集成测试复核。
- 验证：`moon check` 0 errors、`moon info` 0 errors、逐包串行全量 **543/543 通过**（26 包）。剩余环境限制（真机渠道验证、长轮询、Gateway 生产接线等）如实记在 `开发说明/SPEC-GAPS-20261222.md` §18.2。

按日期倒序记录每次推送到远端的变更，同一天多次推送合并为一节，列出提交哈希、关键改动与验证结果。推送前必须同步更新 [README.md](README.md) 与本文。

## 2026-12-29

### `a18b88c` — Slash 命令系统（Runtime 确定性控制接口）

- 渠道对话入口拦截 `/` 命令，共 18 条：`/help`、`/status`、`/new`、`/clear`、`/reset`、`/undo`、`/sessions`、`/resume`、`/model`、`/models`、`/temperature`、`/permissions`、`/usage`、`/tools`、`/skills`、`/tasks`、`/cancel`、`/compact`。
- 仅主人私聊可用；群聊与非主人私聊统一返回权限提示。命令不写 `messages`、不产生 `llm_usage`，`/compact` 是唯一 LLM 例外（用量记 `task_id='slash:compact'`）。
- 会话、模型、温度、权限按 `chat.<account_id>.<channel>.<peer_id>.<field>` 持久化；`Session::find_owned` 做归属校验，设置透传至下一轮普通对话；同 `(channel, peer)` 命令串行执行，命令日志脱敏。
- 修复 QQ 被动回复：`encode_action_for` 返回 `{"protocol":...,"request":...}`，从 `request` 子对象取 `path`/`body`；移除排障用明文日志。
- 新增 18 条命令测试；逐包串行全量回归 **498/498 通过**，`moon check` 0 errors；试验机真实 QQ 验证 `/help`、`/status`、`/new` 后普通消息落新会话均通过。

### `f86e82b` — 文档与许可证

- 整合 `开发说明/`，补 Apache-2.0 许可证，重写面向外部读者的 README。

### `908aba0` — 工具链适配

- 显式调用 `MemoryBackend::recall_scene` 适配新 moonc，刷新 `moon info` 生成注释。

## 2026-12-24

### `d4fa162` — SPEC wave3 补齐

- E8 循环单事务落库（`Session::append_batch`）、`Visibility::Console` 与 FTS 降级测试、cron 月末/闰年/跨年边界、插件 drain/卸载停进程/连续失败降级、工具超时测试、yanzhi 免打扰/群管意图/情绪持久化/boot 自毁接线。

### `f9e99d5` — SPEC wave2 补齐

- 调度循环真正启动（到点跑 Agent）、工具统一入口走 `execute` 并注册 terminal/memory/schedule、Milky/OneBot/群 @ 运行时、记忆注入对话与召回 + owner 通道/改写/Markdown 导入、摘要压缩与策略 trait、任务取消与日志、cmd 侧 L10 vault-only key/doctor IPC + 服务/CLI 审计、调度测试改为轮询消除并行竞争。

## 2026-12-23

### `22b6f57` — SPEC wave1 补齐

- 真流式/限流/usage 全路径、记忆注入与召回、审计与用量接线、插件 host RPC 与权限、调度器 skipped 与失败隔离、控制台审计与记忆/插件写接口 + PBKDF2 + SSE、yanzhi 四包 manifest + 世界 tick + 工具注册、发行链校验与更新检查。

## 2026-12-22

### `6c01342` — 团队开工前基线

- 收拢 105 项未提交改动，含 QQ 渠道/协议层/A2A/密钥库。

## 2026-12-03

### `8371ccc` — Milky 协议 SDK

- 纯 MoonBit 的 Milky 协议 SDK 与研心桥接。

## 2026-11-30

- `010900e` / `d122610` / `faca693`：建立 monorepo 与根文档（README、CAPABILITY-MAP、13 份 SPEC、HANDOFF、DECISION-PACK），合入 `yanxin/` 与 `yanzhi/`。
