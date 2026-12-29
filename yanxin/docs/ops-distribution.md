# ops-distribution 模块说明（V1）

> 对应 spec：`../../../开发说明/SPEC-ops-distribution.md`；计划：`tasks/plan-ops-distribution.md`；账本：`tasks/todo-ops-distribution.md`。

## 内容

| 目录 | 内容 |
| --- | --- |
| `installer/` | `install.sh`（含 `--dry-run`）/ `uninstall.sh` / `upgrade.sh`（备份 + 回滚） |
| `systemd/` | `yanxin.service`（主进程 supervisor） |
| `docker/` | `Dockerfile`（运行阶段，预编译二进制）/ `docker-compose.yml` / `entrypoint.sh` |
| `scripts/` | `build-release.sh` / `verify-release.sh` / `smoke.sh` |
| `ci/` | GitHub Actions 构建（`build.yml`）与发布（`release.yml`）模板 |
| `docs/` | `install.md` / `upgrade.md` / `rollback.md` |

## 发行包结构

```text
yanxin-<version>/
├── bin/yanxin
├── systemd/yanxin.service
├── installer/{install,uninstall,upgrade}.sh
├── examples/config.yml
└── VERSION
```

## 命令

```bash
# 构建发行包
ops-distribution/scripts/build-release.sh

# 校验发行包（解包 → version → init → doctor）
ops-distribution/scripts/verify-release.sh dist/yanxin-linux-x64.tar.gz

# 安装（先看计划）
sudo ./installer/install.sh --dry-run
sudo ./installer/install.sh

# 升级
sudo ./installer/upgrade.sh --package /path/to/yanxin-linux-x64.tar.gz
```

## 已知偏差

1. 真机安装 / systemd / Docker build 未在当前环境验证（无 root / 可能无 Docker），列为人工验收。
2. `yanxin migrate` 第一版只搬人格文件；记忆 / 统计 / 会话迁移待补。
3. 版本检查（远端清单比较）只定义了清单格式，客户端逻辑未接线。
4. CI 模板需在真实仓库启用后验证。
