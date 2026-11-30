# 交接文档：研心 / 研志 V1

> 交接时间：2026-11-30（最新）
> **新会话请先读完本文，再动手。**

---

## 0. 一句话现状

**仓库**：<https://cnb.cool/aoye666/yanxin-v1>（CNB **私有**，monorepo，`moon.work` 含 `yanxin` + `yanzhi`）
**12 个模块的 SPEC 全部走完**，可运行产物齐备：

| 仓库目录 | 模块 | 状态 |
| --- | --- | --- |
| `yanxin/` | foundation / agent-engine / memory / plugin-system / scheduler / tool-runtime / channel-gateway | ✅ 全部任务完成 |
| `yanxin/` | llm-gateway | ✅ 13/13（vault 接线 / provider.models 严格校验待补） |
| `yanxin/` | web-console | ✅ 认证 + 登录页 + 工作台 + SSE/WS + 对话发送；任务创建待补 |
| `yanxin/` | ops-distribution | ✅ CLI（version/console/migrate）+ 安装器 + systemd + Docker + 打包 + CI |
| `yanzhi/` | yanzhi-plugins（world / companion / group / media / preset） | ✅ 纯逻辑层（25 测试） |
| `yanzhi/` | yanzhi-agent | ✅ 包清单 + 组装 + boot.md + verify + `yanzhi` CLI |

- **测试**：`moon check` 0 errors；`moon test` **yanxin 232 + yanzhi 25 全绿**
- 发行包可构建，`ops-distribution/scripts/verify-release.sh` 通过
- Web 控制台 agent-browser 实测：登录 → 总览卡片 → 各页面渲染

## 0.1 剩余工作（按优先级）

| # | 工作 | 入口 | 备注 |
| --- | --- | --- | --- |
| 1 | **web-console 任务创建 / 取消** | `yanxin/web-console/api.mbt` | 对话已可发送（`/api/chat/send`）；任务只读 |
| 2 | **SSE 真实事件源** | `yanxin/web-console/sse.mbt` + `server.mbt` | 端点已通，事件源待接日志 / 任务轨迹 / 聊天 chunk |
| 3 | **yanzhi 插件打包为 sidecar** | `yanzhi/{world,companion,group,media,preset}/` | 当前是库；需编译成可执行 + `plugin-system` 启动编排 |
| 4 | **llm-gateway vault 密钥读取** | `yanxin/llm-gateway/governance.mbt` | 现在只读 `YANXIN_KEY_<REF>` 环境变量 |
| 5 | **provider.models 严格校验** | `yanxin/llm-gateway/retry.mbt` | 端点层已校验别名；候选 model 未校验 |
| 6 | **真实渠道联调（Milky）** | `yanxin/channel-gateway/milky.mbt` | 需要 LLBot / Milky.Net 协议端 |
| 7 | **ops-distribution 真机验证** | `yanxin/ops-distribution/installer/` | 当前环境无 root/systemd，只跑了 `--dry-run` |
| 8 | **人类 review** | `yanxin/tasks/todo-llm-gateway.md` | 账本最后一项 |

## 0.2 服务器自检记录（2026-11-30 重启后）

- 磁盘：`/data` 79%（清理 `_build` 后剩 1.8G）；`/tmp` 是独立 tmpfs 256M，**编译大包时要留意**
- 两个 git 仓库 `fsck` 通过，最新提交：`yanxin e4150c3` / `yanzhi 3789829`
- 重建后 `moon test`：yanxin 227 + yanzhi 25 全绿

---

## 1. 立刻能做的事

```bash
# 0) 克隆（HTTPS + 访问令牌：用户名 cnb，密码 token）
git clone https://cnb.cool/aoye666/yanxin-v1
cd yanxin-v1

export PATH="$HOME/.moon/bin:$PATH"
export MOON_CC="$HOME/toolchain/cc-wrapper.sh"

# 1) 全仓检查（workspace 会同时检查 yanxin + yanzhi）
moon check                        # 预期 0 errors
moon test                         # 预期 yanxin 232 + yanzhi 25 全绿
moon fmt --check

# 2) 构建 CLI
cd yanxin && ./scripts/build-native.sh

# 3) 冒烟
BIN=./_build/native/release/build/aoye/yanxin/cmd/yanxin/yanxin.exe
$BIN version --json
$BIN init --data-dir /tmp/t1
$BIN doctor --data-dir /tmp/t1

# 4) 起 Web 控制台（首次会打印初始管理员密码）
$BIN console --data-dir /tmp/t1 --port 8787

# 5) 装研志
cd ../yanzhi && ./build 2>/dev/null || moon build cmd/yanzhi --release --target native
```

预期：`moon check` 0 errors；`moon test` 全绿；`yanxin version --json` 输出 `{"version":"0.1.0",...}`。

---

## 2. 项目是什么

**研心（yanxin）= MoonBit native、无 DSH、多进程的开源 Agent 基底。**
**研志（yanzhi）= 跑在研心上的官方 Agent（四模式 + 官方插件）。**

已批准的关键决策（不要重新讨论）：

| 主题 | 决策 |
|---|---|
| 运行时 | 纯 MoonBit native，彻底脱离 DSH/Cordis |
| 进程拓扑 | core / gateway / console / plugin-sidecar，JSON-RPC 互联，core 是唯一状态所有者 |
| 插件 | 第一版 native sidecar 热插拔；Wasm 第二步；不做 `.so` 内加载 |
| 记忆 | 核心内置（SQLite FTS + 向量），可插拔后端；ReMe 只是可选 provider |
| 知识分层 | Agent 级统一记忆 + 群级独立记忆空间 |
| 个性化 | `AGENTS.md` / `SOUL.md` / `USER.md` + `boot.md`（初始化后自毁） |
| 模式 | 模式 = 人格基底 + 提示 + 工具权限 + 记忆可见性 + 触发策略的组合，不是独立 Agent |
| 渠道 | 官方支持 Milky / QQ 官方 / OneBot 11 兼容；Satori/Telegram 实验 |
| AI 网关 | 独立子命令 `yanxin gateway`，OpenAI 兼容，只做路由+治理+观测，**不做计费** |
| 开源协议 | Apache-2.0 |
| 首发平台 | Linux + Docker；Windows 第二里程碑；移动端未来 |

完整能力地图：`CAPABILITY-MAP.md`（12 个模块、构建顺序）。

---

## 3. 仓库与目录结构

**仓库**：<https://cnb.cool/aoye666/yanxin-v1>（CNB **私有仓**；认证：用户名填 `cnb`，密码填访问令牌，令牌需有该仓库读权限）

```bash
git clone https://cnb.cool/aoye666/yanxin-v1 yanxin-v1
```

**这是 monorepo**：`moon.work` 声明了两个 MoonBit 模块，workspace 依赖可直接解析。

```text
yanxin-v1/
├── moon.work                   ← workspace：./yanxin + ./yanzhi
├── README.md                   ← 项目总览
├── HANDOFF.md                  ← 本文（先读）
├── CAPABILITY-MAP.md           ← 12 模块能力地图（已批准）
├── SPEC-<module>.md            ← 12 份模块规格
├── docs/DECISION-PACK.md       ← 成本/风险/方案对比
├── yanxin/                     ← 基底（git 历史保留）
│   ├── moon.mod                ← 依赖 async@0.22.5、moonyaml@0.2.1、本地 aoye/yanxin
│   ├── foundation/             ← 9 个包 + 5 个 C stub（SQLite/SHA256/OpenSSL/UDS/PTY）
│   ├── llm-gateway/ agent-engine/ memory/ plugin-system/
│   ├── scheduler/ tool-runtime/ channel-gateway/ web-console/
│   ├── ops-distribution/       ← installer / systemd / docker / scripts / ci / docs
│   ├── cmd/yanxin/             ← CLI：init/doctor/serve/gateway/backup/restore/console/migrate/version
│   ├── docs/                   ← HANDOFF-<module>.md（每模块的坑与偏差）
│   ├── tasks/                  ← plan-*.md + todo-*.md（账本）
│   └── scripts/                ← build-native / test-native / ...
└── yanzhi/                     ← 官方 Agent（git 历史保留）
    ├── world/ companion/ group/ media/ preset/   ← 五组插件（纯逻辑层）
    ├── agent/                  ← 包清单 / 组装 / boot.md / verify
    ├── cmd/yanzhi/             ← install / verify / version
    └── docs/HANDOFF-yanzhi-agent.md
```

**可参考的旧代码**：`/data/dsh/home/yanxin/repo/moon/`（旧研心 TS 仓库里的 MoonBit 包）
- 9 个包共 6,850 行零 js 依赖（qqbot / setup / memory / audit / schedule / window / admin / console / media / world 纯逻辑）
- `world` 的 `bind.mbt`+`host.mbt`+`loop.mbt` 共 740 行依赖 `@js_async`，需换 native 实现

## 4. 环境与构建（踩坑清单，必读）

### 4.1 工具链

```bash
export PATH="$HOME/.moon/bin:$PATH"        # moon 不在默认 PATH
export MOON_CC="$HOME/toolchain/cc-wrapper.sh"  # native 编译需要 C 编译器
```

`cc-wrapper.sh` 转发给 `zig cc`。**注意：`./scripts/build-native.sh` 和 `test-native.sh` 已自动设置这两个变量**，直接跑脚本即可；只有单独跑 `moon` 命令时才需要手动设。

### 4.2 已知环境坑

| 坑 | 现象 | 处理 |
|---|---|---|
| 磁盘写满 | `ENOSPC` / `No space left on device` | `_build` 会涨到 400M+；`du -sh _build` 查，必要时 `rm -rf _build` 重编 |
| zig 缓存被清 | 链接报 `crt1.o` / `libc.so.6` 找不到 | `rm -rf ~/.cache/zig` 后跑一次任意 C 编译，缓存自动重建（约 58M） |
| `async@0.22.10` 不兼容 | `moonc v0.10.20` 报 `timer_id not found` | 钉死 `async@0.22.5`（`moon.mod` 已钉） |
| `moonbit-community/yaml` 不兼容 | `StringBuilder(capacity=)` 报错 | 已换 `moonbitstack/moonyaml@0.2.1` |

### 4.3 MoonBit 语法/API 坑（会反复踩）

| 写法 | 正确写法 |
|---|---|
| `s.to_ascii_uppercase()` | `s.to_upper()` |
| `StringBuilder::new()` | `StringBuilder()` |
| `s.get_view(end=n).to_owned()` | `s[:n].to_owned()`（`get_view` 返回 `StringView?`） |
| `pub fn f(x : Int = 1)` | `pub fn f(x~ : Int = 1)` — **默认值必须带标签** |
| `enum E { A }` 当错误 | `suberror E { A }` — 只有 suberror 能 `raise` |
| `@llm_gateway.f()` | `@llm-gateway.f()` — 包名含连字符时保留连字符 |
| `catch { e => raise e }` | 子错误类型与 `Error` 不匹配会编译失败；用 `priv enum` 包装返回 |
| `write_file(append=true)` | 必须同时给 `create_mode=@fs.CreateMode::OpenOrCreate`，否则覆盖 |
| `Json` 有 `Boolean` 构造器 | 实际是 `True` / `False` |
| `@json.parse` 在多行字符串 | 用 `let x = #| ...` 赋值再传，不要直接放进调用 |
| 字段名 `module` / `method` / `alias` / `override` | 都是保留字，改名（`module_name` / `method_name` / `alias_name` / `override_value`） |
| 子包 import 同仓主包 | 子包必须有独立 `moon.pkg` 并显式 `import "aoye/yanxin/llm-gateway"`，否则类型全丢 — **建议尽量不拆子包** |
| 测试引用同包符号 | 用 `@pkg.name` 全限定，否则 `test_unqualified_package` 警告 |

---

## 5. 未解决问题（优先级最高）

### 5.1 曾经的阻塞 bug —— 已全部修复

| # | 问题 | 状态 |
|---|---|---|
| B1 | `@http` 同进程 server/client 的 accept 不返回 | ✅ 已修（提交 `824d286`），`openai_test.mbt` / web-console `server_test.mbt` 均有真实 HTTP 往返 |
| B2 | SIGTERM 不优雅退出 | ✅ 已修（提交 `5d11394`），`serve_stop` / `gateway_stop` 正常打印 |

### 5.2 llm-gateway 仍存在的 3 项

1. 并发限流（`max_concurrency` 令牌桶）未实现
2. vault 密钥读取未接线（当前只读 `YANXIN_KEY_<REF>` 环境变量）
3. `provider.models` 严格校验未做（别名候选可指向未声明模型）

详见 `yanxin/docs/HANDOFF-llm-gateway.md`。

### 5.3 web-console 仍缺的 2 项

1. 对话发送 / 任务创建未接 `agent-engine`（只有只读列表与 SSE 骨架）
2. 真实浏览器交互只做过登录 + 总览 + 系统 / 定时页，其余页面待补

### 5.4 foundation 的 6 项偏差

详见 `yanxin/docs/HANDOFF-foundation.md`，最关键是：IPC 用 TCP 回环而非 Unix socket。

---

## 6. 已完成模块状态

| 模块 | 位置 | 规模 / 证据 |
| --- | --- | --- |
| `foundation` | `yanxin/foundation/` | 9 包 + 3 个 C stub（SQLite / SHA-256 / OpenSSL / UDS / PTY） |
| `llm-gateway` | `yanxin/llm-gateway/` | 配置 / 路由 / 错误分类 / SSE / usage / embeddings / 重试 / HTTP 层，31 测试 |
| `agent-engine` | `yanxin/agent-engine/` | 15 任务，Agent / 会话 / 任务 / 上下文 / 压缩 / 审批 / 模式 |
| `memory` | `yanxin/memory/` | 14 任务，桶 / FTS5 / 向量 / 召回 / 去重 / 衰减 / ReMe 导入 |
| `plugin-system` | `yanxin/plugin-system/` | 12 任务，manifest / sidecar / RPC / 权限 / 退避 / blue-green |
| `scheduler` | `yanxin/scheduler/` | 12 任务，cron / interval / once / 窗口 / 持久化 |
| `tool-runtime` | `yanxin/tool-runtime/` | 14 任务，工具模型 / 沙箱 / 内置工具 / 执行入口 / MCP / 插件工具 |
| `channel-gateway` | `yanxin/channel-gateway/` | 13 任务，统一消息模型 / 三协议 / 账号 / 身份 / 路由 / 重连 |
| `web-console` | `yanxin/web-console/` | 认证 / 登录页 / 外壳 / 工作台 API / SSE / WS 终端 / 文件 / 记忆 / 定时 |
| `ops-distribution` | `yanxin/ops-distribution/` | installer / systemd / docker / build-release / verify / CI |
| `yanzhi-plugins` | `yanzhi/{world,companion,group,media,preset}/` | 世界 / 陪伴 / 群聊 / 媒体 / 预设，25 测试 |
| `yanzhi-agent` | `yanzhi/agent/` + `yanzhi/cmd/yanzhi/` | 包清单 / 组装 / boot.md / verify / CLI，12 测试 |

---

## 7. 下一步（建议顺序）

### 阶段 1：可行性验证 —— ✅ 全部完成（2026-11-27）

| 轮次 | 内容 | 结果 |
|---|---|---|
| 1–2 | **UDS stub** | ✅ `foundation/ipc/uds.c` + `uds.mbt`；`IpcServer` 已切 socket 路径 |
| 3–4 | **PTY stub** | ✅ `foundation/process/pty.c` + `pty.mbt`；宿主机可用，容器沙箱 `EACCES` 属环境限制 |
| 5 | 修 B2（SIGTERM） | ✅ 根因是「取消是协作式的、`catch` 捕不到」，清理改 `defer` |
| 6 | 修 B1（`@http` 同进程） | ✅ 定位为 `run_forever` 与外层 task group 嵌套；改手动 accept |

### 阶段 2：按模块推进 —— ✅ 12 个模块全部落地（2026-11-27 ~ 11-30）

| 模块 | 状态 | 提交 |
| --- | --- | --- |
| `agent-engine` | ✅ 15 任务 | `93eef63` |
| `memory` | ✅ 14 任务 | `691bac1` |
| `plugin-system` | ✅ 12 任务 | `5eb797a` |
| `scheduler` | ✅ 12 任务 | `4dfc445` |
| `tool-runtime` | ✅ 14 任务 | `b6e8ba0` |
| `channel-gateway` | ✅ 13 任务 | `b9c5ac5` |
| `web-console` | ✅ 认证/外壳/API/SSE/WS | `29d08ae` |
| `ops-distribution` | ✅ 14 任务 | `66b16d7` |
| `llm-gateway` 补齐 | ✅ embeddings/重试/密钥 | `5ed932b` |
| `yanzhi-plugins` | ✅ 18 任务（纯逻辑层） | yanzhi `e78c95f` |
| `yanzhi-agent` | ✅ 13 任务 | yanzhi `3789829` |

### 阶段 3：收尾（进行中）

1. web-console 对话发送 / 任务创建接 `agent-engine`
2. yanzhi 五组插件编译为 sidecar + `plugin-system` 启动编排
3. llm-gateway 并发限流 / vault 接线 / provider.models 严格校验
4. 真实渠道联调（Milky）
5. 人类 review

---

## 8. 工作约定

### 代码

- 包内按职责拆小文件，不用巨型 `util`/`misc`
- 公开 API 收窄；`suberror` 表达可恢复错误，核心路径禁止 `panic`
- 跨进程只用 JSON；进程内用强类型
- 外部输入在边界校验，内部不重复防御
- 日志走 `foundation/log`，不直接 `println`

### 测试

- 表驱动优先
- 每个模块至少覆盖：正常路径、错误路径、边界
- 不访问外网（用假 server）
- 不依赖真实 QQ / LLM

### 提交

- 每个模块完工提交一次，message 写清模块与验证结果
- 交接文档必写「已验收 / 未验收 / 已知偏差」

### 与用户协作

- **spec 和 plan 都要等批准**，不要自己往下推（2026-11-30 起用户已授权：后续模块不再逐项等批准，可自主推进到底）
- 偏差要主动登记，不要隐瞒
- 无法完成的事直接说，不要用「大概是 XXX 问题」搪塞
- 服务器重启后先自检（磁盘 / git / check / test）再继续

---

## 9. 关键文件索引

| 要做什么 | 看哪个文件 |
|---|---|
| 了解整体架构 | `CAPABILITY-MAP.md` |
| 判断要不要继续 | `docs/DECISION-PACK.md` |
| 看某模块怎么设计 | `SPEC-<module>.md`（12 个都在根目录） |
| 知道某模块有啥坑 | `yanxin/docs/HANDOFF-<module>.md` |
| 查 IPC 协议 | `yanxin/docs/IPC.md` |
| 查 CLI 用法 | `yanxin/docs/foundation.md` |
| 看任务进度 | `yanxin/tasks/todo*.md` |
| 装发行包 | `yanxin/ops-distribution/docs/install.md` |
| 研志插件实现 | `yanzhi/{world,companion,group,media,preset}/` |
| 研志安装器 | `yanzhi/agent/` + `yanzhi/cmd/yanzhi/` |
| 搬旧研心代码 | `/data/dsh/home/yanxin/repo/moon/` |

---

## 10. 环境变量与凭据

**代码里不存真实密钥**。当前约定：

| 场景 | 方式 |
| --- | --- |
| provider API Key | 环境变量 `YANXIN_KEY_<KEY_REF大写>`，单 provider 可用 `YANXIN_KEY` |
| 渠道凭据 | `config.yml` 只写 `key_ref`，真实值放 vault / 环境变量 |
| 控制台管理员 | `yanxin console` 首次启动生成并打印一次，哈希存 DB |

`parse_gateway_config` 会检测看起来像密钥的值并拒绝写入 `config.yml`。

### 常用命令

```bash
# 起控制台（首次会打印初始管理员密码）
yanxin console --data-dir ~/.yanxin --port 8787

# 装研志到研心数据目录
yanzhi install --data-dir ~/.yanxin
yanzhi verify --data-dir ~/.yanxin

# 构建发行包
./ops-distribution/scripts/build-release.sh
./ops-distribution/scripts/verify-release.sh dist/yanxin-linux-x64.tar.gz
```
