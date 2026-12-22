# 研心 V1（MoonBit）

**研心（yanxin）** = MoonBit native、无 DSH、多进程的开源 Agent 基底。
**研志（yanzhi）** = 跑在研心上的官方 Agent（四模式 + 五组官方插件）。

> 仓库为 **私有**。克隆时用户名填 `cnb`，密码填 CNB 访问令牌。

## 仓库结构（monorepo）

`moon.work` 声明 workspace，两个 MoonBit 模块一起构建：

```text
.
├── moon.work              # workspace：./yanxin + ./yanzhi
├── yanxin/                # 基底（10 个模块）
├── yanzhi/                # 官方 Agent（五组插件 + 安装器）
├── CAPABILITY-MAP.md      # 12 模块能力地图（已批准）
├── SPEC-<module>.md       # 各模块规格（12 份）
├── HANDOFF.md             # ★ 交接文档，先读这个
└── docs/DECISION-PACK.md  # 成本/风险/方案对比
```

## 30 秒上手

```bash
# 私有仓：用户名 cnb，密码填访问令牌
git clone https://cnb.cool/aoye666/yanxin-v1
cd yanxin-v1

export PATH="$HOME/.moon/bin:$PATH"
export MOON_CC="$HOME/toolchain/cc-wrapper.sh"   # native 编译需要 zig cc wrapper

moon check            # 0 errors
moon test             # yanxin 227 + yanzhi 25，全绿
moon fmt --check
```

构建与冒烟：

```bash
cd yanxin && ./scripts/build-native.sh
BIN=./_build/native/release/build/aoye/yanxin/cmd/yanxin/yanxin.exe

$BIN version --json
$BIN init --data-dir /tmp/yanxin-demo
$BIN doctor --data-dir /tmp/yanxin-demo

# Web 控制台（首次启动打印初始管理员密码）
$BIN console --data-dir /tmp/yanxin-demo --port 8787

# 装研志
cd ../yanzhi && moon build cmd/yanzhi --release --target native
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

测试：**yanxin 227 passed / yanzhi 25 passed**，`moon check` 0 errors。

> yanzhi 的 25 是整个 `yanzhi/` 模块的合计：五组插件 world 5 / companion 3 / group 3 / media 1 / preset 1（共 13），加 agent 12。不要把 25 重复计到五组插件头上。

## 开发约定

- **先读 `HANDOFF.md`**：现状、剩余工作、环境坑、MoonBit 语法坑都在里面。
- 模块级细节看 `yanxin/docs/HANDOFF-<module>.md`。
- 每步跑 `moon check` + `moon test`；改完跑 `moon fmt`。
- 依赖版本钉子：`moonbitlang/async@0.22.5`（0.22.10 与 moonc 不兼容）。
- 不要把真实密钥写进 `config.yml`；provider key 走环境变量 `YANXIN_KEY_<REF>`。

## 许可

Apache-2.0
