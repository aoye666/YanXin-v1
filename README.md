# 研心 V1（YanXin）

**研心（YanXin）** 是一个用 [MoonBit](https://www.moonbitlang.com/) 编写的、native 编译、多进程架构的开源 Agent 基底，不绑定任何特定 Agent 平台。
**研志（YanZhi）** 是运行在研心之上的官方 Agent，提供四种工作模式与五组插件（世界、陪伴、群聊、媒体、预设）。

本仓库是 monorepo，`moon.work` 同时构建 `yanxin/`（基底）与 `yanzhi/`（官方 Agent）。

## 主要能力

- **模型网关**：多 Provider 路由、真实流式输出、限流与重试、token 用量统计、embedding；密钥只走环境变量或密钥库，不落配置文件。
- **Agent 与记忆**：会话/任务/上下文管理、策略与审批、单事务落库；SQLite 记忆引擎支持 FTS5 与向量召回、场景可见性、写回与 Markdown 导入，后端可插拔。
- **工具与插件**：内置工具统一执行入口（审计 + 超时）、MCP 客户端、PTY 终端；单次对话的工具循环最多 120 轮；插件以 sidecar 进程运行，经 JSON-RPC 与宿主通信，受 manifest 权限约束。
- **调度与渠道**：cron / 间隔 / 一次性任务，支持月末、闰年与跨年边界；渠道网关适配 Milky、QQ 官方与 OneBot 11（QQ 官方长连接回复遇 401 自动刷新 access token 重试）。
- **Web 控制台**：REST API、SSE 事件流、WebSocket 终端、PBKDF2 认证、初始化向导、配置与审计。
- **发行与运维**：CLI（`version` / `init` / `doctor` / `console`）、systemd 单元、Docker 配置、打包与校验脚本。
- **研志**：世界 tick、群管意图、免打扰、情绪与画像、记忆写回、预设打包。

## 快速开始

### 前置依赖

- [MoonBit 工具链](https://www.moonbitlang.com/)（`moon` / `moonc`）
- C 编译器：MoonBit native 后端需要 `cc`（或 `zig cc`）。若系统没有 gcc/clang，可用 Zig 自带的 `zig cc` 并设 `MOON_CC` 指向包装脚本。

```bash
export PATH="$HOME/.moon/bin:$PATH"
# 例如用 zig cc（无系统 gcc 时）：
# export MOON_CC="$HOME/toolchain/cc-wrapper.sh"
```

### 检查与测试

```bash
moon check
moon test --release
```

`web-console` 必须加 `--release`：其认证测试使用 120,000 轮 PBKDF2，debug 构建会非常慢。

在内存较小的机器上（例如 4 核 / 4GB），不要跑无限制的全量并发编译；设 `RAYON_NUM_THREADS=1` 并逐包串行测试：

```bash
moon test yanxin/web-console --release -j 1 --no-parallelize
```

### 构建与启动

```bash
cd yanxin
./scripts/build-native.sh
BIN=./_build/native/release/build/aoye/yanxin/cmd/yanxin/yanxin.exe

$BIN version --json
$BIN init --data-dir /tmp/yanxin-demo
$BIN doctor --data-dir /tmp/yanxin-demo

# Web 控制台：首次启动会打印初始管理员密码
$BIN console --data-dir /tmp/yanxin-demo --port 8787
```

配置模型密钥时不要写进 `config.yml`，通过环境变量 `YANXIN_KEY_<REF>` 或密钥库提供。

## Slash 命令

在渠道对话里以 `/` 开头的消息由 Runtime 直接执行，不进入 Agent 循环、不写会话历史、不产生模型用量（`/compact` 是唯一例外）。**仅主人私聊可用**，群聊与非主人私聊一律返回权限提示；群聊恒只读。

| 命令 | 说明 |
| --- | --- |
| `/help` | 查看帮助 |
| `/status` | 查看当前会话、模型、温度、权限与工具状态 |
| `/new` | 开启新会话 |
| `/clear` | 清空当前会话历史（保留全部状态偏好） |
| `/reset` | 清空历史并重置模型 / 温度 / 权限（保留当前会话） |
| `/undo` | 撤回上一轮对话 |
| `/sessions [n]` | 列出最近会话 |
| `/resume <session_id>` | 归属校验后切换会话 |
| `/model [list\|set <provider/model>]` | 查看 / 切换模型 |
| `/models` | 列出可用模型 |
| `/temperature [0-2\|reset]` | 查看 / 设置温度 |
| `/permissions [set normal\|plan\|approval\|deny]` | 查看 / 设置权限模式 |
| `/usage` | 查看 token 用量（区分普通对话与 `/compact`） |
| `/tools` | 列出可用工具 |
| `/skills` | 列出技能 |
| `/tasks [list\|cancel <id>]` | 查看 / 取消任务 |
| `/cancel [id]` | 取消任务（`/tasks cancel` 别名，不能中断正在执行的对话） |
| `/compact` | 压缩当前会话历史（同步摘要，失败不动原历史） |

会话、模型、温度、权限偏好按 `chat.<account_id>.<channel>.<peer_id>.<field>` 存储；清理历史不会删除长期记忆，`/undo` 不保证撤销已形成的记忆。同一 `(channel, peer)` 的命令串行执行。

## 仓库结构

```text
.
├── moon.work                  # workspace：./yanxin + ./yanzhi
├── yanxin/                    # 研心基底（10 个模块）
├── yanzhi/                    # 研志官方 Agent 与五组插件
├── .github/                   # CI 工作流、DCO 检查脚本与 PR 模板
├── 开发说明/                   # ★ 全部开发文档（规格、能力地图、现状、交接）
├── AGENTS.md                  # 仓库协作约定（含推送前文档要求）
├── CHANGELOG.md               # 更新日志
├── CONTRIBUTING.md            # 贡献指南（DCO、代码风格、测试基准、提交步骤）
├── DCO.txt                    # Developer Certificate of Origin 1.1
├── LICENSE                    # Apache-2.0
└── README.md                  # 本文
```

## 文档

更新日志见 [CHANGELOG.md](CHANGELOG.md)。开发文档入口在 [开发说明/README.md](开发说明/README.md)：

- [CAPABILITY-MAP.md](开发说明/CAPABILITY-MAP.md) — 12 个模块的职责、依赖与构建顺序
- [SPEC-GAPS-20261222.md](开发说明/SPEC-GAPS-20261222.md) — 13 份 SPEC 的逐条对齐结果、Wave 1–4 进展与剩余缺口
- `开发说明/SPEC-*.md` — 13 份模块规格与验收标准
- [HANDOFF.md](开发说明/HANDOFF.md) — 交接记录与环境注意事项
- [DECISION-PACK.md](开发说明/DECISION-PACK.md) — 早期方案与成本决策

各包另有模块级说明在 `yanxin/docs/`，发行安装说明在 `yanxin/ops-distribution/docs/`。

## 当前状态

`moon check` 0 errors，CI 全量 `moon test --release` **578/578 通过**（2026-12-30）；小内存机器的逐包串行测试方式见 [CONTRIBUTING.md](CONTRIBUTING.md)。
与 13 份 SPEC 的对齐仍在推进，尚未完成的能力与真机验证项见 [SPEC-GAPS-20261222.md](开发说明/SPEC-GAPS-20261222.md)。
本次合并（2026-12-31）验证：`moon check` 0 errors；`moon test yanxin/agent-engine --release` 54/54；`moon test yanxin/web-console --release` 103/103；默认模型按 `models.default` 别名解析。

## 许可

本项目采用 [Apache License 2.0](LICENSE)。仓库中随附的第三方 C 源码（如 SQLite amalgamation）沿用各自原许可证。

## 参与

欢迎 issue 与 PR。完整贡献流程（DCO 签署、代码风格、测试基准、提交步骤）见 [CONTRIBUTING.md](CONTRIBUTING.md)。所有提交需带 `Signed-off-by` 行（`git commit -s`），表示接受 [DCO.txt](DCO.txt)；不要求签署 CLA。改动请附对应测试，并保证 `moon check` 与相关包测试通过；涉及 SPEC 能力的改动请同步更新 `开发说明/SPEC-GAPS-20261222.md`。

CI 在 PR 与推送到 `main` 时运行：PR 额外检查 DCO 签署；随后 `moon update` 刷新依赖索引，执行 `moon check`、`moon build --target native --release` 与 `moon test --release`。测试步骤把 `YANXIN_TEST_EXEC_ROOT` 指向 runner 临时目录（插件夹具需要可执行的文件系统）。配置见 `.github/workflows/ci.yml`。

**维护者向远端推送 `main` 前必须同时更新 `README.md` 与 `CHANGELOG.md`**：README 反映当前能力与状态，CHANGELOG 按日期记录本次推送涉及的提交与验证结果。本机 `.git/hooks/pre-push` 会拦截漏改其中任一文件的 `main` 推送；外部贡献者无需改这两份文件，由维护者合并时统一更新。
