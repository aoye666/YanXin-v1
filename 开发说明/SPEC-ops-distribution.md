# Spec: ops-distribution — V1

> Module id: `ops-distribution`
> Repository: `yanxin`
> Status: draft
> 依据：`CAPABILITY-MAP.md`、`SPEC-foundation.md`、`SPEC-web-console.md`
> 上游决策：Q60（Linux tar.gz + systemd / Docker；Windows 第二里程碑；不做自动升级）、Q61（`yanxin migrate` 向导）、Q85（备份策略）、Q101（首发 Linux + Docker）、Q102（不做清单）

## Objective

把研心打包成**可安装、可升级、可回滚**的发行物：
- Linux：`tar.gz` + `install.sh`（注册 systemd 服务）
- Docker：官方镜像 + `docker-compose.yml` 模板
- CLI 补全：`yanxin console`（启动 Web 控制台）、`yanxin migrate`（旧研心数据迁移）、`yanxin version`（版本检查）
- CI：构建 / 测试 / 发布流水线

**不做**自动静默升级（Q102）：只做版本检查 + 手动下载提示。

### 用户故事

- 作为用户，我下载 `yanxin-linux-x64.tar.gz`，解压跑 `./install.sh`，`systemctl status yanxin` 显示 active，浏览器打开控制台。
- 作为用户，我用 `docker compose up -d` 起一套研心，数据卷持久化，重启不丢。
- 作为用户，我升级时下载新包、跑安装脚本，安装器保留数据目录并支持回滚到上一版。
- 作为从旧研心迁移的用户，我跑 `yanxin migrate --from <旧目录>`，人格 / 记忆 / 配置导入新 Agent 目录。
- 作为运维者，`yanxin doctor` 能检查数据目录、数据库、端口、服务状态。

## Tech Stack

- 安装器：POSIX shell（`install.sh` / `uninstall.sh`）
- 服务管理：systemd unit（`yanxin.service`）
- 容器：多阶段 Dockerfile（构建 MoonBit native → 运行精简镜像）+ Compose
- CI：CNB / GitHub Actions（构建 linux-x64 + 测试 + 产物归档）
- 版本：`yanxin version` 输出语义化版本 + git sha；更新提示读取发布清单（JSON）

## Project Structure

```text
yanxin/ops-distribution/
├── installer/
│   ├── install.sh        # 解压 / 校验 / 注册 systemd / 初始化数据目录
│   ├── uninstall.sh      # 停服务 / 保留数据 / 可选删除
│   └── upgrade.sh        # 备份 → 替换二进制 → 重启 → 健康检查
├── systemd/
│   └── yanxin.service    # 主进程 supervisor unit（含 console/gateway 子服务）
├── docker/
│   ├── Dockerfile        # 多阶段：moon build → distroless/debian-slim 运行
│   ├── docker-compose.yml
│   └── entrypoint.sh
├── scripts/
│   ├── build-release.sh  # 构建 tar.gz + sha256 + 版本清单
│   ├── verify-release.sh # 解包 → 起服务 → doctor → 停止
│   └── smoke.sh          # 安装后冒烟（init/doctor/serve --help）
├── ci/
│   ├── build.yml         # 编译 + moon test + 打包
│   └── release.yml       # tag 发布产物
└── docs/
    ├── install.md
    ├── upgrade.md
    └── rollback.md
```

## CLI 补全

| 命令 | 说明 |
| --- | --- |
| `yanxin console` | 启动 Web 控制台（web-console 模块），独立进程 / 可被 supervisor 拉起 |
| `yanxin migrate` | 旧研心数据迁移向导：`--from <旧目录> --to <新数据目录> [--dry-run]` |
| `yanxin version` | 输出版本 + git sha + 数据目录 |
| `yanxin doctor` | 已有；补检查控制台端口、数据库可写、磁盘余量 |

## 安装器行为

```text
install.sh
  1. 检查 root / systemd / 目标目录
  2. 校验 tar.gz 的 sha256（随包提供 SHA256SUMS）
  3. 解压到 /opt/yanxin/<version>，symlink /opt/yanxin/current
  4. 复制 systemd unit → /etc/systemd/system/yanxin.service
  5. 首次安装：yanxin init --data-dir /var/lib/yanxin
  6. systemctl daemon-reload && enable --now yanxin
  7. yanxin doctor
upgrade.sh
  1. 备份当前数据目录（foundation backup）
  2. 停服务 → 切换 symlink 到新版本 → 启动 → doctor
  3. 失败自动回滚 symlink + 恢复备份
```

## Docker

- 多阶段：builder 用 `moonbitlang/core` + moon 工具链构建；runtime 用 `debian:bookworm-slim`（PTY / OpenSSL 需要）。
- 数据卷：`/var/lib/yanxin`、配置 `/etc/yanxin`。
- 入口：`yanxin serve`（supervisor 内部拉起 console/gateway）。
- `docker compose` 暴露控制台端口仅 `127.0.0.1:8787`（默认）。

## 版本与更新

- `VERSION` 文件 + git sha；`yanxin version --json` 输出结构化信息。
- 更新检查：请求发布清单（可配置 URL 或离线文件），比较语义版本，提示「有新版本 + 下载地址」，**不自动下载/安装**。
- 发布清单示例：`{"channel":"stable","version":"0.2.0","download":"...","sha256":"..."}`。

## Boundaries

- **Always：**
  - 安装器幂等（重复执行不破坏数据）
  - 升级前自动备份，失败可回滚
  - 数据目录与二进制分离（`/opt/yanxin` vs `/var/lib/yanxin`）
  - Docker 镜像不带明文密钥（密钥走挂载 / 环境变量）
- **Ask first：**
  - 改变安装路径或 systemd unit 名
  - 改变发布产物结构
  - 引入新的发布平台
- **Never：**
  - 静默自动升级（Q102）
  - 在安装脚本里 `curl | sh` 执行远程脚本
  - 把数据目录放进容器可写层（必须卷）

## Testing Strategy

- `build-release.sh`：本地构建 tar.gz，解包到临时目录，校验内容清单与 sha256。
- `install.sh --dry-run`：不写系统目录，只打印计划。
- Docker：`docker build` + `docker run --rm yanxin version`（CI 环境有 Docker 时）。
- `verify-release.sh`：解包 → `yanxin init --data-dir /tmp/...` → `yanxin doctor` → `yanxin version`。
- `yanxin migrate --dry-run`：用假旧目录（persona/presets/config 小样本）验证映射报告。
- 不访问真实发布服务器（清单用本地文件）。

## Success Criteria

1. `build-release.sh` 产出 `yanxin-linux-x64.tar.gz` + `SHA256SUMS`，解包后 `yanxin version` 正常。
2. `install.sh --dry-run` 输出完整安装计划；实跑（有 root / systemd 的环境）后 `systemctl status yanxin` active。
3. `upgrade.sh` 失败场景能回滚到上一版并恢复数据。
4. Docker 镜像构建成功，`docker run --rm yanxin version` 正常；compose 起服务后控制台 200。
5. `yanxin console` 能启动 Web 控制台。
6. `yanxin migrate --dry-run` 输出旧数据映射报告（人格 / 记忆 / 配置）。
7. `yanxin doctor` 覆盖控制台端口、数据库可写、磁盘余量。
8. `yanxin version --json` 输出 `{version, git_sha, data_dir, channel}`。
9. CI 跑通 `moon check` + `moon test` + 打包。

## Out of Scope (Deferred)

- Windows EXE / 绿色包（第二里程碑，Q101）
- macOS / Android / iOS（未来）
- 自动静默升级（Q102）
- Kubernetes / Helm
- 云厂商 marketplace 上架
