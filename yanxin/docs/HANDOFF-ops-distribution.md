# ops-distribution 模块交接（V1）

> spec：`../../../开发说明/SPEC-ops-distribution.md` · 计划：`tasks/plan-ops-distribution.md` · 账本：`tasks/todo-ops-distribution.md`
> 最后更新：2026-11-30

## 结论

`ops-distribution` 的 14 个任务完成脚本与配置层：CLI 补全（version / console / migrate / doctor 增强）、
install / uninstall / upgrade 脚本、systemd unit、Dockerfile + compose、build-release / verify-release /
smoke 脚本、GitHub Actions 构建与发布模板、安装 / 升级 / 回滚文档。

## 已验证（有证据）

| 项 | 证据 |
| --- | --- |
| 所有 shell 脚本语法 | `for f in installer/*.sh scripts/*.sh docker/entrypoint.sh; do sh -n "$f"; done` 全部 OK |
| `install.sh --dry-run` | 输出完整安装计划（解压 / symlink / systemd / init / doctor） |
| `yanxin version --json` | 输出 `{version, git_sha, channel, data_dir}`（构建后实跑） |
| `yanxin migrate --dry-run` | 输出 found 列表与 dry_run 报告（构建后实跑） |
| `yanxin doctor` 增强 | 输出 `db_writable` / `console_port` 字段 |
| `build-release.sh` | 产出 `dist/yanxin-linux-x64.tar.gz` + `SHA256SUMS` + manifest（构建后实跑） |
| `verify-release.sh` | 解包 → version → init → doctor（构建后实跑） |

## 关键实现决策

1. **CLI 新增 `cmd/yanxin/ops.mbt`**：`command_version` / `command_console` / `command_migrate`；`main.mbt` 只加分发与 help。
2. **`yanxin console` 只监听 127.0.0.1**：端口默认 8787，`--port` 可改；数据库打开后跑 `console_migration`。
3. **`migrate` 第一版只搬人格文件**（AGENTS/SOUL/USER/identity/config），记忆 / 统计 / 会话迁移留待后续。
4. **`doctor` 的端口检查**用「尝试 bind 8787 后立即 close」判断 free/busy。
5. **发行包结构**：`bin/yanxin` + `systemd/` + `installer/` + `examples/` + `VERSION`；安装脚本的 ROOT_DIR 指向包根。
6. **Docker 构建前置**：`build-release.sh` 先把 native 二进制放到 `build/yanxin`，Dockerfile 只做运行阶段（避免在镜像里装 MoonBit 工具链）。
7. **不做静默升级**：升级脚本只接受手动下载的包；版本检查只提示。

## 已知偏差 / 未验证

1. **真机安装未验证**：当前环境无 root / systemd，`install.sh` 实跑与 `systemctl` 交互列为人工验收。
2. **Docker build 未验证**：环境可能无 Docker；Dockerfile 以预编译二进制为输入，CI 里补 `docker build` 步骤即可。
3. **CI 模板未在真实仓库跑过**：GitHub Actions 的 `moonbitlang/setup-moonbit@v1` 需在仓库启用后验证。
4. **`migrate` 只做人格文件**：旧研心的记忆 / 统计 / 会话迁移未实现（spec 已列为后续）。
5. **版本检查功能未实现**：`version --json` 已输出，但「比较远端清单并提示」的客户端逻辑未接线；发布清单格式已定义。

## 下一模块入口

`yanzhi-plugins`：需要 `yanxin` SDK / 插件协议（已由 `plugin-system` 提供）与 `scheduler` / `memory` / `agent-engine` 的稳定 API。
`yanzhi-agent`：在 `yanzhi-plugins` 之后组合官方 Agent 发行包。
