# 决策辅助信息包

> 生成时间：2026-11-27
> 用途：供你判断「研心/研志 V1 是否继续、怎么继续」
> 数据来源：`yanzhi-v1/yanxin`（新仓）与 `yanxin/repo/moon`（现有研心 MoonBit 包）实测

---

## 1. 已投入（可验证）

| 项 | 数值 |
|---|---|
| 轮次 | 16 轮 |
| 生产代码 | 3,658 行 MoonBit |
| 测试代码 | 1,032 行 |
| 测试用例 | 56 个，全绿 |
| 模块 | foundation 完成（15/15 任务）、llm-gateway 完成 10/13 |
| vendored C | SQLite 3.54.1 amalgamation（27 万行，不算我们的代码） |
| 自写 C stub | 2 个（SQLite bridge 168 行、OpenSSL/SHA-256 83 行） |

**产出速率**：约 230 行生产代码/轮。

**各包规模**：

```text
foundation/platform    152
foundation/config      257
foundation/log         573
foundation/audit       232
foundation/storage     579
foundation/secrets     216
foundation/ipc         442
foundation/process     140
llm-gateway          1,745
cmd/yanxin             354
```

---

## 2. 剩余工作量（关键：可搬多少）

现有研心 `moon/` 目录共 **7,590 行 MoonBit**，按可搬性分三类：

### 可直接搬（6,850 行，零 js 依赖）

| 包 | 行数 | 内容 |
|---|---|---|
| `qqbot` | 1,193 | QQ 官方 WebSocket 协议、事件转换、富媒体请求体 |
| `setup` | 988 | 初始化向导状态机 |
| `memory` | 782 | ReMe 回答拆分、注入措辞、召回逻辑 |
| `audit` | 721 | 会话主体、执行器识别、shell 记录组装 |
| `schedule` | 486 | cron 五字段解析、下次触发计算 |
| `window` | 461 | 窗口时段判定 |
| `admin` | 435 | 管理员判定 |
| `console` | 365 | 控制台页面判定、批处理 |
| `media` | 128 | 上传路径约定 |

**这 5.5k 行搬过来即可用**，不需要重写逻辑，只需改包名和 `@tool` 引用。

### 需适配（740 行，占 world 包的 36%）

| 文件 | 行数 | 问题 |
|---|---|---|
| `world/loop.mbt` | 397 | 依赖 `@js_async`，需换 native async |
| `world/bind.mbt` | 217 | JS FFI 导出层，native 下要重写成 IPC 注册 |
| `world/host.mbt` | 126 | Host trait 的 JS 实现声明，需换 native 实现 |

world 包的其余 1,291 行（`types` / `intent` / `observe` / `bot_loop` + 三个测试文件）**零 js 依赖，可直接搬**。

### 需新写（估 10,000–14,500 行）

| 模块 | 估算 | 说明 |
|---|---|---|
| `agent-engine` | 3,000–4,000 | Agent 生命周期、会话、任务、上下文、计划/审批、模式 |
| `tool-runtime` | 3,000–4,000 | 内置工具、MCP 客户端、**PTY 终端**（最重，需要 C stub 或 openpty） |
| `plugin-system` | 2,500–3,500 | manifest、sidecar 进程、JSON-RPC、权限、SDK |
| `web-console` | 3,000–4,000 | REST/SSE/WebSocket、工作台、配置模式、11+ 页面 |
| `memory` 存储层 | 1,500–2,500 | SQLite FTS + 向量检索（现有 782 行只是召回逻辑） |
| `channel-gateway` | 1,500 | Milky 协议适配（qqbot 1,193 已可搬） |
| `ops-distribution` | 800–1,500 | 安装器、Docker、systemd、打包 |
| `scheduler` 执行层 | 500 | 现有 486 行只是 cron 计算 |

### 总量结论

| 项 | 行数 |
|---|---|
| V1 预计总量 | 20,000–25,000 行 |
| 已写 | 4,690 |
| 可搬（几乎零成本） | 6,850 |
| 需适配 + 新写 | 10,740–15,240 |
| **按 230 行/轮** | **还需 44–63 轮纯编码** |
| 加上搬迁调试 + 集成 + 真机验收 | **实际 70–100 轮** |

---

## 3. 未解决的阻塞问题（2 个）

| 问题 | 现象 | 影响面 | 排查难度 |
|---|---|---|---|
| `@http` 同进程 server/client | `@http.get` 连本进程 `@socket.TcpServer` 时 `accept` 不返回；同样模式在另一测试里却通 | 阻塞所有 HTTP 端到端测试（网关、控制台） | 中——需要读 async 库 event loop 源码 |
| SIGTERM 不优雅退出 | 进程以 143 退出，`set_global_cancellation_signals` 未生效 | 阻塞优雅关闭、子进程清理验证 | 中——需要确认 API 在 native 下的约束 |

**这两个不解决，后面 web-console、channel-gateway 的验收都做不了。**

---

## 4. MoonBit 生态缺口（需要自己补的）

| 缺口 | 影响的模块 | 补法 | 已验证 |
|---|---|---|---|
| Unix domain socket | IPC（替代 TCP 回环） | C stub `socket(AF_UNIX)` + `bind`/`connect`/`accept` | ❌ 未试 |
| PTY / 伪终端 | tool-runtime 交互式终端 | C stub `openpty`/`forkpty` | ❌ 未试 |
| SHA-256 | 审计哈希链 | C stub 调 OpenSSL | ✅ 已做（31 行） |
| SQLite | 存储 | native-stub 编 amalgamation | ✅ 已做 |
| AES-GCM | 密钥保险箱 | C stub 调 OpenSSL | ✅ 已做 |
| Wasm 插件运行时 | plugin-system 第二步 | `wasm-tools` + Component Model 链路 | ❌ 链路长 |
| 动态库热加载 | 插件进程内热插拔 | 当前 MoonBit native 不支持导出 `.so` | ✅ 已确认不可行 |

**6/7 项有明确补法，2 项（UDS、PTY）需要验证。**

---

## 5. 方案对比

| 维度 | A. 继续 MoonBit 全量重写 | B. 保留 DSH + 业务层 MoonBit 化 | C. 维持现状 |
|---|---|---|---|
| 剩余轮次 | 70–100 | 15–25 | 0 |
| 终态依赖 | 只有 MoonBit 编译器 | DSH + MoonBit | DSH |
| 部署形态 | 单二进制 | Node + MoonBit 产物 | Node |
| 生态风险 | 全部自担 | DSH 升级需跟 | 跟 DSH |
| 已投入能否复用 | 全部 | foundation 部分废弃 | — |
| 失败时的退路 | 半成品 + 现有研心 | 现有研心继续跑 | — |
| 最大不确定性 | UDS/PTY stub 能否跑通 | DSH 版本锁死 | 无 |

---

## 6. 给你判断的几个问题

不是要你回答，是帮你定位真实目标：

1. **你要的是「研心不依赖 DSH」，还是「研心能长期自己维护」？**
   前者只有 A 能达成；后者 B 就够。

2. **你能接受「研心停更 3 个月」吗？**
   A 需要持续投入，期间现有研心只能小修小补。

3. **MoonBit 是你想长期用的技术栈，还是「顺便练手」？**
   如果是练手，foundation + llm-gateway 已经证明了：native 二进制、C FFI、async IO、SQLite、OpenSSL 全都能接。

4. **UDS 和 PTY 这两个 C stub，你能接受吗？**
   它们决定 A 方案是否可行。我可以先各花 1–2 轮做最小验证，再决定。

---

## 7. 建议的下一步（如果你选 A）

按风险从高到低，先验证再铺量：

1. **2 轮**：UDS stub 验证（`AF_UNIX` 监听 + 连接，跑通一次 round-trip）
2. **2 轮**：PTY stub 验证（起一个交互式 shell，读写一次）
3. **2 轮**：修 `@http` 同进程 bug + SIGTERM 取消
4. 以上全过 → 按模块顺序推进（agent-engine → memory → plugin-system → …）
5. 任一项失败 → 回退到 B 方案，已写的 foundation/gateway 仍有价值（可作为独立组件）

**这 6 轮是「A 方案可行性验证」，比直接铺 100 轮更省。**
