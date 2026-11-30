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

## Docker

```bash
cd docker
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
