# Plan: yanzhi-agent — V1

> Spec: `../../../开发说明/SPEC-yanzhi-agent.md` · 账本：`tasks/todo-yanzhi-agent.md`

## 目标与边界

把研志组装成可安装的官方 Agent 包：包清单 + 安装器 + 世界模板 + boot.md + 验收。
**只写骨架，不预置人格**；安装幂等；`config.yml` 追加不覆盖。

## 阶段划分

### Phase 1：包模型与组装

| 任务 | 内容 | 验收 | 规模 |
| --- | --- | --- | --- |
| Task 01 | `yanzhi.package.json` 模型与校验 | 解析 / 版本比较 / 未知字段拒绝 | M |
| Task 02 | 组装：写 Agent 记录与 persona 骨架 | 目录与文件生成、只含骨架 | M |
| Task 03 | 世界模板快照写入 | `world.yml` 可被 world 包解析 | S |
| Task 04 | 安装幂等与 `--force` | 二次安装不覆盖；force 覆盖 | M |

### Phase 2：初始化与配置

| 任务 | 内容 | 验收 | 规模 |
| --- | --- | --- | --- |
| Task 05 | `boot.md` 生成 / 完成判定 / 自毁 | 完成后文件不存在 | M |
| Task 06 | 渠道配置骨架（追加不覆盖） | YAML 片段可解析、无明文密钥 | M |
| Task 07 | 插件目录与 enable 清单 | 五组插件目录齐全 | S |

### Phase 3：CLI 与验收

| 任务 | 内容 | 验收 | 规模 |
| --- | --- | --- | --- |
| Task 08 | `yanzhi install` CLI | `--data-dir` / `--force` / `--dry-run` | M |
| Task 09 | `yanzhi verify` 检查器 | 逐项检查 + 明确失败原因 | M |
| Task 10 | `yanzhi version` | 输出包版本与依赖版本 | S |

### Phase 4：验收与文档

| 任务 | 内容 | 验收 | 规模 |
| --- | --- | --- | --- |
| Task 11 | 端到端安装测试（tmp 数据目录） | install → verify 全绿 | M |
| Task 12 | 四模式 / 插件 manifest 校验对接 | 调用 agent-engine / plugin-system | M |
| Task 13 | 文档与交接 | `docs/HANDOFF-yanzhi-agent.md` | S |

## 风险与缓解

| 风险 | 缓解 |
| --- | --- |
| 安装器误写人格内容 | 测试断言骨架不含人格文案；`persona.skeletonOnly` 硬约束 |
| 覆盖用户已有文件 | 默认跳过 + `--force`；config 只追加 |
| 版本漂移 | `requires.yanxin` 校验，失败给明确提示 |
| 插件 manifest 与基底不匹配 | 复用 `plugin-system.validate_manifest` |
| 数据目录权限 / 路径差异 | 全部用 `--data-dir` 显式传入，不依赖默认路径 |