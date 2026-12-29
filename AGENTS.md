# 研心 V1 仓库约定

- 简体中文沟通，第一人称「青名」，直接、不绕弯、不加免责声明。
- 不调用 skillhub_search / skillhub_install / 插件搜索，除非明确要求。
- 本机 4 核 / 3.8G 且 CPU 无 AVX2：严禁无限制全量并发编译。测试用 `RAYON_NUM_THREADS=1` 逐包串行（`moon test <pkg> --release -j 1 --no-parallelize`），`MOON_CC` 指向 zigcc 包装脚本，TMPDIR 指向 `/data/dsh/home/.cache/moon-tmp`。
- `moon fmt <files>` 会格式化整个包，不要全量 fmt 既有文件。
- 试验机变更要备份 + 回滚 + 验证；部署二进制先 `cp` 到 `*.new` 再 `mv -Tf`，避免 `Text file busy`。
- 凭据贴进对话即视为已泄露，提醒吊销换新，不要输出 token。

## 推送前必须做的事

**每次向远端推送前，必须同时更新 `README.md` 与 `CHANGELOG.md`**：

1. `README.md`：同步当前能力（含 Slash 命令表）、当前状态（测试通过数）与文档入口。
2. `CHANGELOG.md`：按日期倒序补一节，列出本次推送涉及的提交哈希、关键改动与验证结果。

本机 `.git/hooks/pre-push` 会拦截漏改其中任一文件的 `main` 推送；不要把凭据或私人对话写进这两个文件，也不要提交 `/data/dsh/home/yanxin-last-turn-prompt.md`。
