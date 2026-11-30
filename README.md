# 研心 V1（MoonBit）

**研心（yanxin）** = MoonBit native、无 DSH、多进程的开源 Agent 基底。
**研志（yanzhi）** = 跑在研心上的官方 Agent（四模式 + 五组官方插件）。

本仓库是 **monorepo**，含两个 MoonBit 模块（`moon.work` 已声明 workspace）：

```text
.
├── moon.work              # workspace：yanxin + yanzhi
├── yanxin/                # 基底（12 个模块中的 10 个）
├── yanzhi/                # 官方 Agent（plugins + agent 安装器）
├── CAPABILITY-MAP.md      # 12 模块能力地图（已批准）
├── SPEC-<module>.md       # 各模块规格（12 份）
├── HANDOFF.md             # ★ 交接文档，先读这个
└── docs/DECISION-PACK.md  # 成本/风险/方案对比
```

## 30 秒上手

```bash
export PATH="$HOME/.moon/bin:$PATH"
export MOON_CC="$HOME/toolchain/cc-wrapper.sh"   # native 编译需要 zig cc wrapper

moon check            # 0 errors
moon test             # yanxin 232 + yanzhi 25，全绿
moon fmt --check
```

构建与冒烟：

```bash
cd yanxin && ./scripts/build-native.sh
./_build/native/release/build/aoye/yanxin/cmd/yanxin/yanxin.exe --help

# 起 Web 控制台（首次启动会打印初始管理员密码）
./_build/native/release/build/aoye/yanxin/cmd/yanxin/yanxin.exe \
  console --data-dir /tmp/yanxin-demo --port 8787

# 装研志
./_build/native/release/build/aoye/yanzhi/cmd/yanzhi/yanzhi.exe \
  install --data-dir /tmp/yanxin-demo
```

## 状态

| 模块 | 状态 |
| --- | --- |
| foundation / agent-engine / memory / plugin-system / scheduler / tool-runtime / channel-gateway | 完成 |
| llm-gateway | 完成（vault 接线、provider.models 严格校验待补） |
| web-console | 认证 / 登录页 / 工作台 / SSE / WS 终端 / 对话发送；任务创建待补 |
| ops-distribution | 安装器 / systemd / Docker / 打包 / CI 完成，真机安装待验 |
| yanzhi 插件（world/companion/group/media/preset） | 纯逻辑层完成，sidecar 打包待补 |
| yanzhi-agent | 安装器 + verify + CLI 完成 |

测试：**yanxin 232 passed / yanzhi 25 passed**，`moon check` 0 errors。

## 开发约定

- **先读 `HANDOFF.md`**：现状、剩余工作、环境坑、MoonBit 语法坑都在里面。
- 模块级细节看 `yanxin/docs/HANDOFF-<module>.md`。
- 每步跑 `moon check` + `moon test`；改完跑 `moon fmt`。
- 生产运行时版本钉子：`moonbitlang/async@0.22.5`（0.22.10 与 moonc 不兼容）。
- 不要把真实密钥写进 `config.yml`；provider key 走环境变量 `YANXIN_KEY_<REF>`。

## 许可

Apache-2.0
