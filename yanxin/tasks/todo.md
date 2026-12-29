# Task List: foundation — V1

> Plan: `tasks/plan.md` · Spec: `../../../开发说明/SPEC-foundation.md`

## Phase 1: 仓库与基础层

- [x] Task 01: 初始化 `yanxin` MoonBit 仓库与构建脚本
  - Acceptance: `moon check`、`moon test`、`moon fmt --check` 通过；`moon build --target native --release` 产出 `yanxin` 可执行文件，`yanxin --help` 可用；仓库含 Apache-2.0 LICENSE、README、`.gitignore`、`scripts/build-native.sh`。
  - Verify: `moon check && moon test && moon fmt --check`；`./scripts/build-native.sh`；`./target/native/release/build/cmd/yanxin/yanxin --help`。
  - Files: `moon.mod`, `moon.pkg`, `cmd/yanxin/main.mbt`, `cmd/yanxin/moon.pkg`, `scripts/build-native.sh`, `README.md`, `LICENSE`.
  - Deps: None. Scope: M.

- [x] Task 02: 实现 platform 路径与数据目录布局
  - Acceptance: `foundation/platform` 提供 `data_dir`、`ensure_layout`、`socket_path`、`logs_dir`、`backups_dir`、`agents_root`；在临时目录创建完整布局；路径越界/非法路径报明确错误；Linux 权限默认 0700。
  - Verify: 单元测试覆盖空目录、已有目录、非法路径、重复 init；`moon test foundation/platform`。
  - Files: `foundation/platform/path.mbt`, `foundation/platform/dirs.mbt`, `foundation/platform/moon.pkg`, `tests/unit/platform_test.mbt`.
  - Deps: Task 01. Scope: S.

- [x] Task 03: 实现结构化日志与审计 sink
  - Acceptance: 六级日志、模块/类别过滤、JSONL 输出、按天/大小轮转、审计日志只追加；日志字段含 trace_id/agent_id/task_id；密钥脱敏函数可测试。
  - Verify: 单元测试覆盖级别过滤、轮转命名、审计不可删除；`moon test foundation/log foundation/audit`。
  - Files: `foundation/log/level.mbt`, `foundation/log/logger.mbt`, `foundation/log/sink_file.mbt`, `foundation/audit/audit.mbt`, `tests/unit/log_test.mbt`.
  - Deps: Task 02. Scope: M.

### Checkpoint: 基础层
- [ ] `moon check`、`moon test`、`moon fmt --check` 全绿
- [ ] `yanxin init` 可创建完整数据目录
- [ ] 日志/审计测试通过

## Phase 2: 配置、存储、密钥

- [x] Task 04: YAML 配置加载、schema 校验与合并
  - Acceptance: 加载 `config.yml`、`agents/<id>/config.yml`、`identity.yml`；YAML → JSON → schema 校验；全局与 Agent 配置按优先级合并；错误包含文件路径、字段路径、原因；未知字段按严格模式报错。
  - Verify: 表驱动测试覆盖合法/缺字段/类型错误/重复键/合并优先级；`moon test foundation/config`。
  - Files: `foundation/config/yaml.mbt`, `foundation/config/schema.mbt`, `foundation/config/merge.mbt`, `foundation/config/moon.pkg`, `tests/unit/config_test.mbt`, `tests/fixtures/config/*.yml`.
  - Deps: Task 02. Scope: M.

- [x] Task 05: SQLite FFI、WAL 连接与事务封装
  - Acceptance: 编译内置 `sqlite3.c` amalgamation；`Db::open` 创建/打开数据库；启用 WAL、foreign_keys、busy_timeout；事务 commit/rollback 正常；错误带 SQLite code 和 message。
  - Verify: 临时数据库测试 open/exec/query/transaction/rollback；`moon test foundation/storage`；构建产物可在无系统 sqlite3 的环境运行。
  - Files: `foundation/storage/sqlite3.h`, `foundation/storage/sqlite3.c`, `foundation/storage/bridge.c`, `foundation/storage/db.mbt`, `foundation/storage/moon.pkg`, `tests/unit/storage_test.mbt`.
  - Deps: Task 01. Scope: M.

- [x] Task 06: 迁移框架与 foundation 表结构
  - Acceptance: `schema_migrations` 表记录版本；按顺序应用迁移；失败回滚；重复应用幂等；提供 `current_version` 查询。
  - Verify: 空库迁移到最新；重复 apply 不重复执行；故意失败迁移回滚；`moon test foundation/storage`.
  - Files: `foundation/storage/migrate.mbt`, `foundation/storage/migrations/001_init.mbt`, `tests/unit/storage_migrate_test.mbt`.
  - Deps: Task 05. Scope: S.

- [x] Task 07: OpenSSL 密钥保险库与钥匙串回退
  - Acceptance: `Vault::init(master_password)`、`Vault::unlock`、`put/get/delete/list`；加密文件权限 0600；错误密码报鉴权失败；系统钥匙串不可用时回退加密 vault；日志不打印明文。
  - Verify: 单元测试 init/unlock/put/get/delete、错误密码、重启后读取；检查磁盘文件权限。
  - Files: `foundation/secrets/crypto_openssl.c`, `foundation/secrets/crypto.mbt`, `foundation/secrets/vault.mbt`, `foundation/secrets/keyring.mbt`, `foundation/secrets/moon.pkg`, `tests/unit/secrets_test.mbt`.
  - Deps: Task 02, Task 03. Scope: M.

### Checkpoint: 配置与数据
- [ ] 配置错误能给出字段级错误
- [ ] SQLite 迁移/回滚/备份快照通过
- [ ] 密钥写入无明文、错误主密码不可解密

## Phase 3: IPC 与进程

- [x] Task 08: JSON-RPC + Unix socket 传输层
  - Acceptance: 服务端/客户端支持请求、响应、事件、超时、取消、断线重连；newline-delimited JSON；单条 8MB 上限；请求 ID 唯一；错误码稳定。
  - Verify: 两个真实进程集成测试（临时 socket）：正常请求、超时、取消、事件推送、断线重连、超大消息拒绝。
  - Files: `foundation/ipc/protocol.mbt`, `foundation/ipc/server.mbt`, `foundation/ipc/client.mbt`, `foundation/ipc/moon.pkg`, `tests/integration/ipc_test.mbt`.
  - Deps: Task 01, Task 03. Scope: L (split into protocol/server-client if needed).

- [x] Task 09: 进程 supervisor 与健康检查/重启
  - Acceptance: 读取 `ServiceSpec` 列表；spawn 子进程；ready 握手；健康检查间隔；崩溃后指数退避重启；记录退出码/重启次数；`SIGTERM` 优雅停止所有子进程；无残留 socket/pid。
  - Verify: 集成测试启动假子进程，杀进程验证重启；SIGTERM 后检查进程/文件清理；`moon test` + `scripts/test-foundation.sh`.
  - Files: `foundation/process/spec.mbt`, `foundation/process/supervisor.mbt`, `foundation/process/health.mbt`, `tests/integration/supervisor_test.mbt`, `tests/fixtures/fake_child/main.mbt`.
  - Deps: Task 08. Scope: L (split supervision state machine / spawn if needed).

- [x] Task 10: CLI `init` / `doctor` / `serve`
  - Acceptance: `init` 幂等创建数据目录；`doctor --json` 检查配置、数据库、socket、进程状态；`serve` 启动 supervisor 并输出结构化启动日志；退出码语义明确。
  - Verify: 空目录 init；重复 init；坏配置 doctor 非零退出；serve + SIGTERM 集成测试。
  - Files: `cmd/yanxin/main.mbt`, `cmd/yanxin/commands/init.mbt`, `cmd/yanxin/commands/doctor.mbt`, `cmd/yanxin/commands/serve.mbt`, `cmd/yanxin/moon.pkg`.
  - Deps: Task 02, Task 04, Task 09. Scope: M.

- [x] Task 11: 备份与恢复
  - Acceptance: `backup` 生成包含 `manifest.json`、SQLite 快照、配置、Agent 目录的备份包；`restore` 校验版本/完整性并恢复到新目录或覆盖当前数据（覆盖前自动保护性备份）；损坏包明确报错。
  - Verify: 备份→恢复后数据一致；损坏 manifest/缺文件/版本不兼容报错；覆盖前保护备份生成。
  - Files: `foundation/storage/backup.mbt`, `cmd/yanxin/commands/backup.mbt`, `cmd/yanxin/commands/restore.mbt`, `tests/integration/backup_test.mbt`.
  - Deps: Task 06, Task 09. Scope: M.

### Checkpoint: 运行闭环
- [x] 两个真实子进程完成请求/响应/事件/超时/取消
- [x] 杀死子进程后自动重启并记录
- [x] `SIGTERM` 优雅退出，无残留

## Phase 4: 集成、性能与硬化

- [x] Task 12: 假子进程集成测试夹具
  - Acceptance: 提供可配置的 fake child（延迟、崩溃、不 ready、事件推送）；测试可并行；临时目录隔离；测试结束清理。
  - Verify: `scripts/test-foundation.sh` 全绿，重复运行 10 次不 flake。
  - Files: `tests/fixtures/fake_child/main.mbt`, `tests/fixtures/fake_child/moon.pkg`, `tests/integration/support/*.mbt`, `scripts/test-foundation.sh`.
  - Deps: Task 09. Scope: S.

- [x] Task 13: 性能基准与长时间运行测试
  - Acceptance: 基准覆盖冷启动、IPC P95、SQLite 查询、日志写入；结果写入 `tests/bench/README.md`；1 小时 soak 无泄漏/无文件句柄暴涨。
  - Verify: 运行 `scripts/bench-foundation.sh`；soak 脚本连续运行 1 小时。
  - Files: `tests/bench/*.mbt`, `scripts/bench-foundation.sh`, `scripts/soak-foundation.sh`, `tests/bench/README.md`.
  - Deps: Task 10, Task 12. Scope: M.

- [x] Task 14: 安全加固与审计不可篡改
  - Acceptance: 数据目录权限检查；密钥/api key 脱敏；审计日志 append-only + hash 链；日志路径穿越防护；IPC socket 权限 0600。
  - Verify: 安全测试用例；检查日志中无密钥模式；审计篡改检测失败。
  - Files: `foundation/audit/hashchain.mbt`, `foundation/log/redact.mbt`, `tests/unit/security_test.mbt`.
  - Deps: Task 03, Task 07, Task 08. Scope: M.

- [x] Task 15: 文档、示例与交接
  - Acceptance: `docs/foundation.md` 覆盖数据目录、配置、IPC、日志、备份、密钥；`README` 有 quickstart；示例配置可运行；交接清单列出已验证/未验证项。
  - Verify: 按文档从空目录执行 init/serve/doctor 成功；文档链接无断链。
  - Files: `docs/foundation.md`, `docs/IPC.md`, `README.md`, `examples/config.yml`, `examples/services.yml`.
  - Deps: Task 10, Task 11, Task 13. Scope: M.

### Checkpoint: 模块完成
- [ ] spec 的 11 条 Success Criteria 全部满足（IPC UDS 与 ready 握手为已知偏差）
- [ ] 人类 review 通过
