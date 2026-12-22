# 升级研心

1. 下载新版本 `yanxin-linux-x64.tar.gz`（或用 `yanxin version` 查看更新提示，不会自动升级）。
2. `sudo ./installer/upgrade.sh --package <新包路径>`

脚本会：备份数据到 `/var/lib/yanxin/backups/upgrade-<时间戳>` → 停服务 → 解压新版本 →
切 symlink → 启动 → `yanxin doctor`；任一步失败自动切回上一版。

## 手动检查更新

```bash
yanxin version --json
yanxin version --check                        # 读默认发布清单
yanxin version --check --manifest ./release-manifest.json   # 离线清单
yanxin version --check --json                 # 结构化结果（脚本用）
```

清单来源依次是 `--manifest <URL 或文件>`、环境变量 `YANXIN_MANIFEST_URL`、默认的
GitHub Release 清单。`--check` 只比较语义版本并打印「新版本 + 下载地址 + sha256」，
不自动下载、不静默安装（Q102）。
