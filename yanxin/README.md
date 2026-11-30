# 研心 Yanxin

研心是一个 MoonBit 原生、无 DSH、多进程的 Agent 基底。它提供 Agent 运行时、AI 网关、记忆、插件系统、工具与终端、调度、通信渠道和 Web 控制台的基础设施。

## 当前状态

模块 `foundation` 规划中：主进程 / 子进程管理、Unix socket + JSON-RPC、配置、SQLite、日志审计、密钥保险库。

## 构建

```bash
./scripts/build-native.sh
```

## 许可

Apache-2.0
