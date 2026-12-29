# Implementation Plan: foundation — V1

Source spec: `../../../开发说明/SPEC-foundation.md`

## Overview

为研心基底实现运行地基：主进程与子进程管理、Unix socket + JSON-RPC、配置与数据目录、SQLite 存储与迁移、结构化日志与审计、OpenSSL 密钥保险库，以及 `yanxin init / serve / doctor / backup / restore` 五个基础命令。本计划只覆盖 `foundation` 模块，不实现 Agent、LLM、记忆、渠道、插件业务或 Web UI。

## Architecture Decisions

- **单一 `yanxin` 二进制**：CLI 与 supervisor 是同一个 native 可执行文件；`yanxin serve` 进入主进程模式，其他子命令是管理操作。
- **IPC 协议**：Unix domain socket 上的 newline-delimited JSON-RPC 2.0；请求/响应/事件统一 envelope，单条上限 8MB，队列 1000 条。Windows 命名管道在第二里程碑实现同一接口。
- **进程模型**：supervisor 负责启动 core / gateway / console / plugin sidecar；foundation 只定义 `ServiceSpec` 与假子进程测试，不内置业务子进程实现。
- **配置分层**：全局 `config.yml` + 每 Agent `config.yml` + `identity.yml`；YAML 用 `moonbit-community/yaml@0.0.10` 转 JSON，再做 schema 校验。
- **存储**：SQLite amalgamation 通过 native-stub 编译进二进制；WAL、foreign_keys、busy_timeout；迁移用 `schema_migrations` 表。
- **加密**：OpenSSL `libcrypto` C FFI；系统钥匙串优先，回退加密文件；主密码由 `web-console` 首次启动设置，foundation 只提供 `Vault::init / unlock`。
- **日志**：结构化 JSONL；TRACE / DEBUG / INFO / WARN / ERROR / FATAL 六级；按模块/类别过滤；按天 14 天或单文件 100MB 轮转；审计日志独立 append-only。
- **平台**：Linux x86_64 首发；platform 包隔离 socket、路径、权限差异，Windows 第二里程碑。

## Task List

### Phase 1: 仓库与基础层
- [x] Task 01: 初始化 `yanxin` MoonBit 仓库与构建脚本
- [x] Task 02: 实现 platform 路径与数据目录布局
- [x] Task 03: 实现结构化日志与审计 sink

### Checkpoint: 基础层
- [ ] `moon check` / `moon test` 通过
- [ ] `yanxin init` 可创建完整数据目录
- [ ] 日志级别、轮转、审计追加有测试

### Phase 2: 配置、存储、密钥
- [x] Task 04: YAML 配置加载、schema 校验与合并
- [x] Task 05: SQLite FFI、WAL 连接与事务封装
- [x] Task 06: 迁移框架与 foundation 表结构
- [x] Task 07: OpenSSL 密钥保险库与钥匙串回退

### Checkpoint: 配置与数据
- [ ] 配置错误能给出字段级错误
- [ ] SQLite 迁移/回滚/备份快照通过
- [ ] 密钥写入无明文、错误主密码不可解密

### Phase 3: IPC 与进程
- [x] Task 08: JSON-RPC + Unix socket 传输层
- [x] Task 09: 进程 supervisor 与健康检查/重启
- [x] Task 10: CLI `init` / `doctor` / `serve`
- [x] Task 11: 备份与恢复

### Checkpoint: 运行闭环
- [ ] 两个真实子进程完成请求/响应/事件/超时/取消
- [ ] 杀死子进程后自动重启并记录
- [ ] `SIGTERM` 优雅退出，无残留

### Phase 4: 集成、性能与硬化
- [x] Task 12: 假子进程集成测试夹具
- [x] Task 13: 性能基准与长时间运行测试
- [x] Task 14: 安全加固与审计不可篡改
- [x] Task 15: 文档、示例与交接

### Checkpoint: 模块完成
- [ ] spec 的 11 条 Success Criteria 全部满足
- [ ] 人类 review 通过

## Risks and Mitigations

| Risk | Impact | Mitigation |
|---|---|---|
| MoonBit YAML 包 API 与版本不兼容 | 高 | Task 04 先做最小解析冒烟；不兼容则换 `moonbitstack/moonyaml` 并记录 delta |
| OpenSSL C FFI 跨平台链接复杂 | 高 | Linux 先跑通；Windows 第二里程碑；封装 `CryptoBackend` 接口 |
| SQLite amalgamation 编译进 native-stub 的构建链 | 高 | Task 05 先做最小 `sqlite3_open` 冒烟；构建脚本固化 |
| 多进程测试不稳定 | 中 | 所有集成测试用临时目录 + 明确 ready 信号 + 超时 |
| 日志/审计写入拖慢主路径 | 中 | 异步 sink、批量写入、可配置采样；审计单独通道 |
| supervisor 在 SIGTERM 时子进程残留 | 中 | 反向进程组 + 超时强杀 + 集成测试覆盖 |
| IPC 消息丢/重复 | 中 | 请求 ID + 幂等测试 + 断线重连用例 |

## Open Questions

无。spec 的开放问题已全部决策；实现中的变化按 delta spec 处理。
