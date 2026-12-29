# 交接文档：研心 / 研志 V1

> 交接时间：2026-11-27
> 上一轮工作：16 轮（foundation 完成 + llm-gateway 大部分完成）
> **新会话请先读完本文，再动手。**

---

## 0. 一句话现状

研心（MoonBit native Agent 基底）的 `foundation` 模块已完工，`llm-gateway` 完成 10/13；全仓 56 个测试通过、基线已提交（`ba9613a`）。下一步是 **6 轮可行性验证**（UDS / PTY / 两个 bug），再决定是否铺开剩余 10 个模块。

---

## 1. 立刻能做的事

```bash
cd /data/dsh/home/yanzhi-v1/yanxin

# 检查（约 3 分钟）
./scripts/test-native.sh          # moon check + test + fmt --check

# 构建
./scripts/build-native.sh

# 冒烟
./_build/native/release/build/cmd/yanxin/yanxin.exe --help
./_build/native/release/build/cmd/yanxin/yanxin.exe init --data-dir /tmp/t1
./_build/native/release/build/cmd/yanxin/yanxin.exe doctor --data-dir /tmp/t1
```

预期：`Total tests: 56, passed: 56, failed: 0`。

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

## 3. 目录结构

```text
/data/dsh/home/yanzhi-v1/
├── HANDOFF.md                  ← 本文
├── CAPABILITY-MAP.md           ← 12 模块能力地图（已批准）
├── SPEC-foundation.md          ← foundation spec（已批准）
├── SPEC-llm-gateway.md         ← llm-gateway spec（已批准）
├── docs/
│   └── DECISION-PACK.md        ← 成本/风险/方案对比（决策用）
└── yanxin/                     ← 基底仓库（git 已初始化，基线 ba9613a）
    ├── moon.mod                ← 依赖：async@0.22.5、moonyaml@0.2.1
    ├── foundation/             ← 9 个包，见 §6
    ├── llm-gateway/            ← 主包（非子包，MoonBit 子包需独立 moon.pkg 很麻烦）
    ├── cmd/yanxin/             ← CLI：init/doctor/serve/gateway/backup/restore
    ├── docs/                   ← foundation.md / IPC.md / HANDOFF-*.md
    ├── tasks/                  ← plan.md + todo.md（foundation）；plan/todo-llm-gateway.md
    ├── scripts/                ← build-native / test-native / bench-foundation / soak-foundation
    ├── tests/bench/README.md   ← 性能基线
    └── examples/config.yml
```

**可复用的现有代码**：`/data/dsh/home/yanxin/repo/moon/`（旧研心仓库）
- 9 个包共 6,850 行 **零 js 依赖，可直接搬**（qqbot 1193 / setup 988 / memory 782 / audit 721 / schedule 486 / window 461 / admin 435 / console 365 / media 128 / world 的纯逻辑 1291）
- `world` 的 `bind.mbt`+`host.mbt`+`loop.mbt` 共 740 行依赖 `@js_async`，需换 native 实现

---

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

### 5.1 两个阻塞 bug

| # | 问题 | 现象 | 已尝试 | 影响 |
|---|---|---|---|---|
| B1 | `@http` 同进程 server/client | `@http.get` 连本进程 `@socket.TcpServer` 时 `accept` 不返回，测试挂到超时。**但同样模式在 `llm-gateway/openai_test.mbt` 里是通的** | 改用 `classify_path` 纯函数测试绕过 | 阻塞所有 HTTP 端到端验收（gateway、console） |
| B2 | SIGTERM 不优雅退出 | `yanxin serve` / `gateway` 收到 TERM 后以 143 退出，`*_stop` 日志不打印 | 调了 `@signal.set_global_cancellation_signals([SIGINT, SIGTERM])`，无效 | 阻塞优雅关闭与子进程清理验证 |

**建议排查路径**：
- B1：读 `~/.moon/lib/../.mooncakes/moonbitlang/async/src/http/server.mbt` 的 `run_forever`，对比 `openai_test.mbt` 里手动 accept 的写法差异；怀疑是 `with_task_group` 内 server+client 的 event loop 调度
- B2：确认 `set_global_cancellation_signals` 必须在 event loop 启动后调用；或改用 `@async.handle_cancellation` + 显式 signal 监听

### 5.2 llm-gateway 的 4 项未完成

1. `/v1/embeddings` 返回 501（`embed` 适配器没写）
2. 重试 / 并发上限 / 令牌桶只在配置里，执行层未接线
3. `key_lookup` 是空实现（`fn(_ref) { "" }`），所有 provider 都用空 key
4. provider 的 `models` 列表未参与路由校验

详见 `yanxin/docs/HANDOFF-llm-gateway.md`。

### 5.3 foundation 的 6 项偏差

详见 `yanxin/docs/HANDOFF-foundation.md`，最关键是：IPC 用 TCP 回环而非 Unix socket。

---

## 6. 已完成模块状态

### foundation（15/15 任务，2591 行）

| 包 | 行数 | 内容 |
|---|---|---|
| `platform` | 152 | 数据目录布局、路径派生 |
| `config` | 257 | YAML→JSON、schema 校验、深度合并 |
| `log` | 573 | 六级日志、模块级覆盖、JSONL、轮转、脱敏 |
| `audit` | 232 | append-only + SHA-256 哈希链、篡改检测 |
| `storage` | 579 | SQLite 3.54.1 amalgamation、WAL、事务、迁移、备份 |
| `secrets` | 216 | AES-256-GCM、PBKDF2、0600 权限 |
| `ipc` | 442 | JSON-RPC、请求/响应/事件、超时、8MB 上限 |
| `process` | 140 | supervisor、状态机、指数退避 |
| `cmd/yanxin` | 354 | CLI 六个子命令 |

C stub：`storage/bridge.c`（168 行）、`audit/sha256.c`（31 行）、`secrets/crypto_openssl.c`（动态加载 libcrypto）

### llm-gateway（10/13 任务，1745 行）

配置解析（拒绝明文密钥）/ 路由回退 / 错误分类 / token 估算 / SSE 解析 / 流式聚合 / 工具调用聚合 / usage 表 / HTTP 层 / `yanxin gateway` 子命令

---

## 7. 下一步（建议顺序）

### 阶段 1：可行性验证（6 轮，强烈建议先做）

| 轮次 | 内容 | 通过标准 |
|---|---|---|
| 1–2 | **UDS stub**：C stub 实现 `AF_UNIX` bind/listen/connect/accept，跑通一次 round-trip | `IpcServer` 能改用 socket 文件路径 |
| 3–4 | **PTY stub**：C stub 调 `openpty`/`forkpty`，起一个交互式 shell，读写一次 | 能创建/写入/读取/终止终端会话 |
| 5 | 修 B1（`@http` 同进程） | 网关端到端测试通过 |
| 6 | 修 B2（SIGTERM） | `yanxin gateway` 收到 TERM 后打印 `gateway_stop` 并释放端口 |

**任一项失败 → 停下来重新评估方案**（见 `../../开发说明/DECISION-PACK.md` §5）

### 阶段 2：按模块推进（约 65–90 轮）

顺序：`agent-engine` → `memory` → `plugin-system` → `tool-runtime` → `scheduler` → `channel-gateway` → `web-console` → `ops-distribution` → 然后 `yanzhi-plugins` / `yanzhi-agent`

**每模块的固定流程**（spec-driven-development）：
1. 写 `SPEC-<module>.md` → **等用户批准**
2. 写 `tasks/plan-<module>.md` + `tasks/todo-<module>.md` → **等用户批准**
3. 逐任务实现，每个任务跑 `moon check` + `moon test`
4. 写 `docs/HANDOFF-<module>.md`，登记偏差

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

- **spec 和 plan 都要等批准**，不要自己往下推
- 偏差要主动登记，不要隐瞒
- 无法完成的事直接说，不要用「大概是 XXX 问题」搪塞

---

## 9. 关键文件索引

| 要做什么 | 看哪个文件 |
|---|---|
| 了解整体架构 | `CAPABILITY-MAP.md` |
| 判断要不要继续 | `../../开发说明/DECISION-PACK.md` |
| 看 foundation 怎么设计的 | `SPEC-foundation.md` |
| 看 gateway 怎么设计的 | `SPEC-llm-gateway.md` |
| 知道 foundation 有啥坑 | `yanxin/docs/HANDOFF-foundation.md` |
| 知道 gateway 有啥坑 | `yanxin/docs/HANDOFF-llm-gateway.md` |
| 查 IPC 协议 | `yanxin/docs/IPC.md` |
| 查 CLI 用法 | `yanxin/docs/foundation.md` |
| 看任务进度 | `yanxin/tasks/todo*.md` |
| 搬旧研心代码 | `/data/dsh/home/yanxin/repo/moon/` |

---

## 10. 环境变量与凭据

本仓库目前**不需要任何凭据**（没有真实上游调用、没有真实 QQ 连接）。

后续需要时：
- LLM Key → `foundation/secrets` 的 vault，`config.yml` 里只写 `key_ref` 引用名
- QQ 渠道凭据 → 同上

**不要把任何真实密钥写进 `config.yml`**——`parse_gateway_config` 会检测看起来像密钥的值并拒绝。
