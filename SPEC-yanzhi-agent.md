# Spec: yanzhi-agent — V1

> Module id: `yanzhi-agent`
> Repository: `yanzhi`
> Status: draft
> 依据：`CAPABILITY-MAP.md`、`SPEC-agent-engine.md`、`SPEC-plugin-system.md`、`SPEC-yanzhi-plugins.md`
> 上游决策：Q65（四模式全启用）、Q81–Q83（不预置人格）、Q90（研心/研志命名）、Q91（研志整合包可选安装）

## Objective

把「研志」组装成一个**可安装的官方 Agent 包**：四模式 + 五组官方插件 + 默认世界模板 + 渠道配置骨架 + 初始化向导骨架，
落到研心的数据目录里，让用户装完后直接能用。

**不预置人格**（Q81–Q83）：`AGENTS.md` / `SOUL.md` / `USER.md` 只给空骨架与说明，
人格由 `boot.md` 对话式初始化生成，完成后 `boot.md` 自毁。
**不重复实现**基底与插件能力：Agent 包只做**组装、清单、安装器与验收**。

### 用户故事

- 作为用户，我下考研心后跑 `yanzhi install --data-dir ~/.yanxin`，得到一个能用的研志（四模式 + 五组插件）。
- 作为用户，装完后第一次启动进入 `boot.md` 对话初始化，填完三份人格文件后 `boot.md` 消失。
- 作为用户，我能在控制台看到研志的 Agent 卡片、四模式、已装插件与世界。
- 作为用户，我不想装研志时可以不装（研心单独可用，Q91）。
- 作为开发者，我能照着 `yanzhi.package.json` 改自己的官方 Agent 包。

## Tech Stack

- MoonBit native（组装 / 校验 / 安装逻辑）+ POSIX shell（`install.sh`）
- 研心基底 API：`agent-engine`（Agent / 模式 / 人格目录）、`plugin-system`（manifest 校验）、`memory`（World 桶）、`scheduler`
- 插件：`yanzhi/plugins`（world / companion / group / media / preset）
- 配置：YAML（`config.yml`）+ JSON（`yanzhi.package.json`）

## Project Structure

```text
yanzhi/agent/
├── moon.pkg
├── package.mbt        # yanzhi.package.json 模型：插件清单 / 模式 / 世界模板 / 版本
├── assemble.mbt       # 组装：写 Agent 记录、persona 骨架、模式、插件注册清单
├── world_template.mbt # 默认世界模板（房间 + 庭院 + 小研 + 团子）
├── boot.mbt           # boot.md 生命周期（生成 / 检测完成 / 自毁）
├── channel_seed.mbt   # 渠道配置骨架（milky 主 / qq-official / onebot11 注释模板）
├── verify.mbt         # 安装验收：目录 / 清单 / 模式 / 插件 / 世界
└── cmd/yanzhi/        # `yanzhi install|verify|version` 可执行入口
```

## 包清单（yanzhi.package.json）

```json
{
  "id": "yanzhi",
  "name": "研志",
  "version": "0.1.0",
  "apiVersion": "1",
  "requires": { "yanxin": ">=0.1.0" },
  "modes": ["companion", "work", "group", "world"],
  "plugins": [
    { "id": "yanzhi.world", "path": "plugins/world", "enabled": true },
    { "id": "yanzhi.companion", "path": "plugins/companion", "enabled": true },
    { "id": "yanzhi.group", "path": "plugins/group", "enabled": true },
    { "id": "yanzhi.media", "path": "plugins/media", "enabled": true },
    { "id": "yanzhi.preset", "path": "plugins/preset", "enabled": true }
  ],
  "world": { "template": "default", "tickSeconds": 60 },
  "persona": { "skeletonOnly": true }
}
```

- `persona.skeletonOnly = true` 是硬约束：安装器只写骨架，不写人格内容。
- `world.tickSeconds = 60`（Q96 贴真实时间，不做加速）。

## 安装产物（落到数据目录）

```text
<data_dir>/
├── agents/yanzhi/
│   ├── AGENTS.md          # 骨架（含说明，不含人格）
│   ├── SOUL.md            # 骨架
│   ├── USER.md            # 骨架
│   ├── boot.md            # 初始化引导（完成后自毁）
│   └── world.yml          # 世界模板快照
├── config.yml             # 追加 channels 注释模板（不覆盖已有配置）
└── plugins/               # 插件目录（enabled 列表）
    ├── yanzhi.world/
    ├── yanzhi.companion/
    ├── yanzhi.group/
    ├── yanzhi.media/
    └── yanzhi.preset/
```

- 目标已存在时默认**跳过并报告**，`--force` 才覆盖（安装幂等）。
- `config.yml` 只追加不覆盖；已有 `channels` 段落时不动。

## boot.md 生命周期（Q81–Q83）

```text
install → 写 boot.md（含初始化步骤与提问清单）
首次对话 → Agent 读 boot.md，按步骤问用户（称呼 / 偏好 / 边界 / 关系）
写 AGENTS.md / SOUL.md / USER.md → 标记完成
完成 → boot.md 自毁（删除），之后不再加载
```

- `boot.mbt` 提供：`write_boot` / `boot_completed` / `destroy_boot`。
- 自毁是**删除文件**，不是清空；删除后 `verify` 应通过。

## 渠道配置骨架

`channel_seed.mbt` 生成注释齐全的 YAML 片段（不写真实凭据）：

```yaml
channels:
  accounts:
    # 主渠道：Milky（协议端 LLBot / Milky.Net 等）
    # - id: qq-main
    #   protocol: milky
    #   endpoint: ws://127.0.0.1:3001
    #   key_ref: milky-main        # 密钥名，真实值存 vault
    #   agent: yanzhi
    #   enabled: true
```

- 默认全部注释掉，用户取消注释并配置凭据即可。

## 验收（verify）

检查项：
1. `agents/yanzhi/` 目录与三份人格文件存在（骨架即可）
2. `boot.md` 状态与「已完成则不存在」一致
3. `world.yml` 可被 `world` 插件解析
4. 五组插件目录存在且 manifest 合法（调用 `plugin-system` 校验）
5. 四模式可用（`agent-engine.builtin_modes`）

## Boundaries

- **Always：**
  - 只写骨架，不预置人格内容
  - 安装幂等（存在跳过、`--force` 才覆盖）
  - `config.yml` 追加不覆盖
  - 校验 `requires.yanxin` 版本
- **Ask first：**
  - 改变包清单结构
  - 改变安装产物目录布局
  - 增加新插件组
- **Never：**
  - 在安装器里写死人格文案
  - 覆盖用户已有的 `config.yml` / 人格文件（除 `--force`）
  - 把真实密钥写进配置文件

## Testing Strategy

- `package.mbt`：清单解析 / 校验 / 版本比较 / 未知字段拒绝。
- `assemble.mbt`：临时数据目录 → 安装 → 断言目录与文件内容（骨架、无默认人格）。
- `boot.mbt`：生成 / 完成判定 / 自毁（文件真删）。
- `world_template.mbt`：模板可被 world 包解析、实体与地点齐全。
- `channel_seed.mbt`：生成的 YAML 片段可解析、无明文密钥。
- `verify.mbt`：完整安装后 verify 通过；删文件后 verify 失败并给明确原因。
- 幂等：连续安装两次不报错、不覆盖。
- 不用真实数据目录（全部 `/tmp`）。

## Success Criteria

1. `yanzhi install --data-dir <tmp>` 生成完整安装产物，`verify` 通过。
2. 重复安装幂等；`--force` 覆盖。
3. 三份人格文件只有骨架，测试断言不含默认人格文案。
4. `boot.md` 完成后自毁，verify 通过。
5. `world.yml` 能被 world 插件解析。
6. 五组插件 manifest 全部通过 `plugin-system` 校验。
7. 四模式齐全（companion / work / group / world）。
8. `config.yml` 追加不覆盖已有内容。
9. 版本不满足时报清晰错误。
10. `yanzhi verify` 对缺文件给出具体原因。

## Out of Scope (Deferred)

- 在线安装 / 下载插件包（Q102 不做在线市场）
- 人格模板库（只给骨架）
- Windows 安装器（第二里程碑）
- 图形化安装向导（控制台向导归 web-console）