# 回滚研心

## 升级失败自动回滚

`upgrade.sh` 在启动失败或 doctor 失败时会自动切回上一版 symlink 并重启服务。

## 手动回滚

```bash
sudo systemctl stop yanxin
sudo ln -sfn /opt/yanxin/<上一版目录> /opt/yanxin/current
sudo systemctl start yanxin
# 如数据也被升级损坏：
sudo yanxin restore --data-dir /var/lib/yanxin --from /var/lib/yanxin/backups/upgrade-<时间戳>
```

## 回滚检查

- `systemctl status yanxin` 为 active
- `yanxin doctor` 通过
- 控制台 `/` 返回 200
