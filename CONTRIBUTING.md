# 贡献指南

欢迎参与研心 V1（YanXin）。本文约定贡献的许可、代码风格、测试基准与提交步骤；参与即表示接受这些约定。

## 贡献规范

- 大的功能、跨模块重构或改变 SPEC 行为的改动，先开 issue 对齐目标与范围；小修（文档、拼写、局部 bug）可以直接提 PR。
- 一个 PR 只做一件事，不混入无关重构、格式化或依赖升级。
- 改动必须带测试；bug 修复带回归测试；不要删除、跳过或放宽断言来换绿。
- 不提交密钥、token、真实用户数据或私人对话（包括测试夹具与文档）。
- 公共 API 变化后运行 `moon info`，提交更新的 `pkg.generated.mbti`。
- 涉及 SPEC 能力的改动同步更新 `开发说明/SPEC-GAPS-20261222.md`。
- 只提交你有权提交的代码。移植或参考第三方代码须在 PR 中注明来源、原项目与许可证，且许可证须与 Apache-2.0 兼容。
- 允许 AI 辅助，但提交者对所有内容负责；PR 描述中说明 AI 参与的范围。
- 外部贡献者**不需要**修改 `README.md` 与 `CHANGELOG.md`，这两份文件由维护者合并时统一更新。
- 对事不对人，保护他人隐私。

## 许可与 DCO

本项目以 Apache License 2.0 发布（见 [LICENSE](LICENSE)）。所有贡献按同一许可证授权，**不要求签署 CLA**。

每个 commit 必须带一行 `Signed-off-by: 姓名 <邮箱>`，表示你确认 [DCO 1.1](DCO.txt) 的全部条款（开发者原创声明）：

- 用 `git commit -s` 自动添加；忘记时用 `git commit --amend -s --no-edit` 给最后一笔补签。
- 签名须与实际提交人一致，并与 commit 作者邮箱一致；多人合写时每个贡献者各签一行。
- AI 不是签署者：由提交者确认自己有权按 Apache-2.0 授权并承担责任。
- 改写历史后确认没有丢签名：`git log --format='%h %s%n%b'`。
- 规则从本指南落地后的新提交开始执行，不追溯既有历史。

CI 会检查 PR 中每个非合并提交的 `Signed-off-by` 是否与作者邮箱一致（`.github/scripts/check-dco.sh`）。

## 代码风格

- 以 MoonBit 官方格式化器 `moon fmt` 为准。仓库存在既有未格式化文件，全仓 `moon fmt --check` 目前不干净，不作为 PR 门槛；只要求本次新增/改动的代码 fmt 干净。
- `moon fmt <file>` 实际会格式化整个包：只处理你改过的文件，不要把同包里未改动的文件顺手格式化；纯格式化改动不要混进功能 PR。
- 命名：函数与值 `snake_case`，类型与枚举构造器 `PascalCase`，包目录小写连字符（如 `web-console`、`agent-engine`），文件 `snake_case`。
- 测试文件：包内 `*_test.mbt`，黑盒 `*_wbtest.mbt`，异步测试用 `async test`。
- 公开 API 加文档注释（`///|` 块）；注释和文档用中文，标识符用英文。
- 错误处理用 `suberror` + `raise`（参考 `ConfigError`），正常失败路径不要靠 panic/fail。
- `moon check` 保持 0 errors，不在改动包引入新 warning。

## 测试基准

- PR 门槛：`moon check` 0 errors，受影响包的测试通过。
- 当前全量基线：`moon test --release` **578/578 通过**（CI，2026-12-30），以 README「当前状态」为准。
- 小内存机器（4 核 / 4GB 级）逐包串行：
  `RAYON_NUM_THREADS=1 moon test <包> --release -j 1 --no-parallelize`
- `yanxin/web-console` 必须加 `--release`（PBKDF2 12 万轮，debug 构建过慢）。
- 测试不依赖外网与真实凭据；网络、模型、渠道上游用假服务或本地夹具模拟。
- 有时序竞争的场景用轮询或隔离临时目录，不要靠固定 `sleep` 赌时序。
- 改 foundation 等性能敏感路径（IPC、SQLite、日志、冷启动）时跑 `yanxin/scripts/bench-foundation.sh`，PR 附前后对比；普通改动不强制。

CI 在 PR 与推送到 `main` 时运行 `moon check`、`moon build --target native --release` 与 `moon test --release`（见 `.github/workflows/ci.yml`）。

## 提交步骤

1. 从 GitHub 的 `main` 分支建分支（fork 或直接建分支均可）：`feat/<scope>`、`fix/<scope>`、`docs/<topic>`；不要直接向 `main` 推送。
2. 开发并补测试，本地跑完 `moon check` 与受影响包测试。
3. 提交：`git commit -s -m "feat(config): 中文摘要"`。沿用 `type(scope): 中文短句`（`feat` / `fix` / `docs` / `test` / `refactor` / `chore` / `spec`），正文写清改了什么、为什么、怎么验证。
4. 推送到你的 fork，向 `main` 开 PR，按 `.github/pull_request_template.md` 填写关联 issue、改动说明、测试命令与结果、AI 参与范围。
5. 等待 CI 通过（DCO 检查与检查/构建/测试）及维护者复核；合并时由维护者统一更新 `README.md` 与 `CHANGELOG.md`。
6. 修改已提交的 commit 用 `git commit --amend -s` 或 rebase，完成后确认 `Signed-off-by` 仍在，别把它弄丢。

## 问题与安全

一般问题直接开 issue。安全漏洞或凭据泄露不要公开贴细节，先私下联系维护者。
