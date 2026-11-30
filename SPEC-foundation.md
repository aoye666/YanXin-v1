# Spec: foundation — V1

> Module id: `foundation`
> Repository: `yanxin`
> Status: draft
> 依据：`CAPABILITY-MAP.md`

## Objective

为研心基底提供稳定的运行地基：主进程与子进程管理、进程间通信、配置与数据目录、SQLite 存储、日志与审计、密钥保险库。foundation 不包含 Agent、LLM、记忆、渠道、插件业务或 Web UI；它只回答一件事：**其他模块能在一个可靠、可观测、可恢复的进程环境里运行。**

### 用户故事

- 作为运维者，我执行 `yanxin serve` 就能启动整套服务，并看到每个子进程的健康状态。
- 作为模块开发者，我可以通过统一的 IPC 注册服务、发请求、收事件，不需要自己造 socket 协议。
- 作为用户，我的配置、密钥、日志和备份都在一个数据目录里，升级或迁移不会丢。
- 作为排障者，我能从日志和 `yanxin doctor` 快速定位是哪个进程、哪个模块、哪次请求出了问题。

## Tech Stack

- MoonBit：`moon 0.1.20261104` / `moonc v0.10.20`（当前工具链基线，后续允许随项目升级）
- 目标平台：`native`（Linux 首发；Windows 第二里程碑）
- 异步与 IO：`moonbitlang/async@0.22.5`
- 配置格式：YAML（`config.yml` / `identity.yml`），解析用 `moonbitstack/moonyaml@0.2.1`（先转 JSON，再做 schema 校验）
- 数据库：SQLite，编译内置 SQLite 3.54.1 `sqlite3.c` amalgamation（native-stub），不依赖系统 `libsqlite3`
- 加密：OpenSSL `libcrypto`（C FFI），系统钥匙串优先、回退加密文件
- 构建：`moon build --target native --release`
- 测试：`moon test` + 独立集成测试脚本

## Commands

> 这是规划命令；实现阶段落地为脚本，不改变含义。

```bash
# 构建（native release）
moon build --target native --release

# 类型检查 / 单元测试 / 格式化
moon check
moon test
moon fmt --check

# 启动整套服务（主进程 + 子进程）
./target/native/release/build/cmd/yanxin/yanxin serve --data-dir ~/.yanxin

# 只做环境自检
./target/native/release/build/cmd/yanxin/yanxin doctor --data-dir ~/.yanxin --json

# 初始化数据目录（幂等）
./target/native/release/build/cmd/yanxin/yanxin init --data-dir ~/.yanxin

# 备份 / 恢复
./target/native/release/build/cmd/yanxin/yanxin backup --data-dir ~/.yanxin --out ./backup.tar.zst
./target/native/release/build/cmd/yanxin/yanxin restore --data-dir ~/.yanxin --from ./backup.tar.zst

# 集成测试（临时数据目录 + 假子进程）
scripts/test-foundation.sh
```

## Project Structure

```text
yanxin/                          # 基底仓库根
├── moon.mod
├── moon.pkg
├── cmd/
│   └── yanxin/                  # yanxin 主进程 / CLI 入口
├── foundation/
│   ├── process/                 # supervisor、子进程生命周期、健康检查
│   ├── ipc/                     # Unix socket / JSON-RPC 传输、请求、事件
│   ├── config/                  # YAML 解析、schema、全局/Agent 配置合并
│   ├── storage/                 # SQLite 连接、迁移、事务、备份快照
│   ├── secrets/                 # 密钥保险库、系统钥匙串适配、加密文件
│   ├── log/                     # 结构化日志、级别、轮转、模块过滤
│   ├── audit/                   # 追加式审计日志
│   └── platform/                # 路径、socket、权限等平台差异
├── tests/
│   ├── unit/                    # 纯逻辑测试
│   └── integration/             # 临时目录 + 真实子进程测试
├── scripts/
│   ├── test-foundation.sh
│   └── build-native.sh
└── docs/
    ├── CAPABILITY-MAP.md
    ├── SPEC-foundation.md
    └── ...
```

## Code Style

- 一个文件一个职责；大文件按功能拆到同一 package 的多个小文件。
- 公开 API 用 `pub` 收窄；内部实现默认私有。
- 错误用 `suberror` 和检查错误表达，核心路径禁止 `panic` / `abort`。
- 跨进程边界只用 JSON；进程内尽量用强类型结构。
- 所有外部输入（配置、IPC、数据库）在边界处校验；内部不重复防御。
- 日志使用统一 logger，不直接 `println`。

示例：

```moonbit
///|
pub suberror ConfigError {
  MissingField(String)
  InvalidValue(field~ : String, reason~ : String)
}

///|
pub fn load_config(path : String) -> Config raise ConfigError {
  let text = @fs.read_file(path) catch {
    _ => raise ConfigError::MissingField("config.yml")
  }
  let raw = @yaml.parse(text) catch {
    _ => raise ConfigError::InvalidValue(field="yaml", reason="语法错误")
  }
  Config::validate(raw)
}
```

## Testing Strategy

- 单元测试：`foundation/config`、`foundation/log`、`foundation/ipc` 的纯逻辑，表驱动。
- 集成测试：每个用例在临时数据目录启动真实主进程和假子进程，结束后清理。
- 数据库测试：临时 SQLite 文件，覆盖迁移、并发、WAL、备份恢复。
- IPC 测试：至少两个进程，覆盖请求/响应、超时、取消、事件推送、断线重连、消息上限。
- 安全测试：密钥文件权限 600、错误密码失败、明文不落盘。
- 不访问外网，不依赖真实 QQ / LLM。
- 目标：foundation 核心路径行覆盖 ≥ 80%，关键错误路径有测试。

## Boundaries

- **Always：**
  - 提交前跑 `moon check`、`moon test`、`moon fmt --check`
  - 所有数据路径限制在 `--data-dir` 内
  - 子进程崩溃必须记录并自动重启（带退避）
  - 所有管理操作进审计日志
- **Ask first：**
  - 引入新的 C 依赖或系统库
  - 修改 SQLite schema 迁移策略
  - 改变 IPC 协议版本
  - 改变数据目录布局
- **Never：**
  - 明文存储密钥
  - 在日志里打印密钥、完整 prompt、图片内容
  - 删除审计日志
  - 在 foundation 里写 Agent / LLM / 渠道 / 插件业务逻辑

## Success Criteria

1. `yanxin init` 在空目录创建完整数据目录结构，重复执行幂等。
2. `yanxin doctor --json` 检查配置、数据库、IPC socket、子进程状态并输出结构化结果。
3. `yanxin serve` 启动主进程，拉起 core / gateway / console 三个假子进程，全部 ready 后报告健康。
4. 杀死任意子进程后 2 秒内自动重启，日志记录退出码、重启次数和退避时间。
5. `SIGTERM` 后按顺序优雅退出，所有子进程在 5 秒内停止，无残留 socket / pid 文件。
6. IPC 请求/响应、事件推送、超时、取消、断线重连全部通过集成测试；本地 P95 往返 < 5ms。
7. SQLite 迁移可从空库建到最新版本，事务回滚正确，备份/恢复后数据一致。
8. 密钥可安全存取，错误主密码无法解密，磁盘上无明文密钥。
9. 日志按模块/级别过滤，JSONL 轮转正确，审计日志只追加不可改。
10. 冷启动到 health ready < 2 秒；主进程空闲内存 < 80MB（不含子进程业务）。
11. Linux x86_64 构建与测试全绿；Windows 平台抽象存在但不作为本模块验收。

## Out of Scope (Deferred)

- 真实 Agent 循环、会话、任务、模式（`agent-engine`）
- LLM 网关、模型路由（`llm-gateway`）
- 记忆存储与检索（`memory`）
- 渠道适配器（`channel-gateway`）
- 插件业务与插件 SDK 细节（`plugin-system`）
- Web UI / REST / SSE / WebSocket（`web-console`）
- Windows 命名管道与 Windows 服务实现（第二里程碑）
- 多机分布式、集群、serverless（未来）
- 自动更新（`ops-distribution` 第二版）

## Decisions (resolved 2026-11-26)

1. YAML 解析：使用现成包 `moonbitstack/moonyaml@0.2.1`；foundation 只负责把 YAML 转成 JSON 后在边界做 schema 校验。
2. 加密实现：使用 OpenSSL `libcrypto`（C FFI）；系统钥匙串优先，回退加密文件。Windows 构建在第二里程碑再补 OpenSSL 链接细节。
3. SQLite：把 `sqlite3.c` amalgamation 作为 native-stub 编译进二进制，不依赖系统 SQLite。
4. 主密码首次设置：由 `web-console` 首次启动页引导设置；foundation 提供 `Vault::init` / `Vault::unlock` 能力，不负责 UI。
5. IPC 消息上限与背压：采用默认值，单条 8MB、队列 1000 条；超过上限直接报错并记录审计。
6. 日志保留：采用默认按天 14 天 / 单文件 100MB；不做按级别分别保留，级别只影响写入和过滤。

## Open Questions

无。以上决策已纳入本 spec；实现中发现新问题按 delta spec 处理。
