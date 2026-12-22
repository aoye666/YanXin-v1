# 安装研心（Linux）

## 从 tar.gz 安装

```bash
tar -xzf yanxin-linux-x64.tar.gz
cd yanxin-0.1.0
sudo ./installer/install.sh --dry-run   # 先看安装计划
sudo ./installer/install.sh
```

安装器会：解压到 `/opt/yanxin/<version>`、切换 `/opt/yanxin/current`、注册
`/etc/systemd/system/yanxin.service`、初始化 `/var/lib/yanxin`、运行 `yanxin doctor`。
`--dry-run` 会先做只读检查：安装包 sha256、systemd 是否可用（`systemctl` + `/run/systemd/system`）、
安装前缀 / 数据目录 / unit 目录是否可写。systemd 不可用时实跑会直接拒绝，容器里请用 Docker 镜像。

## Docker

镜像是多阶段构建：builder 装 MoonBit 工具链从源码编译 native 二进制，runtime 是
`debian:bookworm-slim`。构建上下文是模块根目录（`yanxin/`）：

```bash
# 在模块根目录（含 moon.mod、ops-distribution/ 的那一层）
docker build -f ops-distribution/docker/Dockerfile -t yanxin:0.1.0 .
docker run --rm yanxin:0.1.0 version
```

或直接起 compose：

```bash
cd ops-distribution/docker
docker compose up -d
```

控制台默认绑定 `127.0.0.1:8787`；数据在 `./data`，配置在 `./config`。
生产环境请在前面加反向代理并启用 TLS。

## 验证

```bash
yanxin version --json
yanxin doctor --data-dir /var/lib/yanxin
curl -s http://127.0.0.1:8787/ | head
```
