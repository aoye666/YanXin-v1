# Plan: ops-distribution — V1

> Spec: `../../../开发说明/SPEC-ops-distribution.md` · 账本：`tasks/todo-ops-distribution.md`

## 目标与边界

把研心做成可安装、可升级、可回滚的发行物：Linux tar.gz + systemd、Docker 镜像 + compose、CLI 补全、CI。
**不做** Windows / macOS / 自动静默升级 / K8s。

## 阶段划分

### Phase 1：CLI 补全

| 任务 | 内容 | 验收 | 规模 |
| --- | --- | --- | --- |
| Task 01 | `yanxin version` / `--json` | 输出版本 + git sha + data_dir | S |
| Task 02 | `yanxin console` | 启动 web-console 的 HTTP 服务 | M |
| Task 03 | `yanxin migrate --from --to --dry-run` | 旧目录映射报告 | M |
| Task 04 | `yanxin doctor` 增强 | 端口 / DB 可写 / 磁盘余量 | S |

### Phase 2：安装器与 systemd

| 任务 | 内容 | 验收 | 规模 |
| --- | --- | --- | --- |
| Task 05 | `install.sh`（含 --dry-run） | 解包 / symlink / 注册服务 / init | L |
| Task 06 | `uninstall.sh` | 停服务 / 保留数据 / 可选删除 | S |
| Task 07 | `upgrade.sh` | 备份 → 切换 → doctor → 失败回滚 | M |
| Task 08 | `systemd/yanxin.service` | 主进程 unit + 环境变量 | S |

### Phase 3：Docker

| 任务 | 内容 | 验收 | 规模 |
| --- | --- | --- | --- |
| Task 09 | 多阶段 Dockerfile | 构建 → `yanxin version` 可运行 | M |
| Task 10 | docker-compose.yml + entrypoint | 数据卷持久化 / 端口绑定 | M |

### Phase 4：构建、CI 与验收

| 任务 | 内容 | 验收 | 规模 |
| --- | --- | --- | --- |
| Task 11 | `build-release.sh` + SHA256SUMS | 产出 tar.gz 与校验文件 | M |
| Task 12 | `verify-release.sh` / `smoke.sh` | 解包 → init → doctor → version | S |
| Task 13 | CI workflow | check + test + 打包 | M |
| Task 14 | 文档 / 交接 / 不 flake | install/upgrade/rollback 文档 | S |

## 风险与缓解

| 风险 | 缓解 |
| --- | --- |
| 安装脚本在无 root/systemd 环境不可测 | `--dry-run` 完整覆盖；真机安装列为人工验收 |
| 升级失败丢数据 | 升级前强制备份 + symlink 回滚 + `verify-release` |
| Docker 构建缺 MoonBit 工具链 | builder 阶段固定工具链版本；CI 缓存 mooncakes |
| 发布产物缺文件 | `build-release.sh` 生成 manifest 并在 verify 中逐项检查 |
| 跨平台路径差异 | 第一版只 Linux；路径统一 `/opt/yanxin` / `/var/lib/yanxin` |
