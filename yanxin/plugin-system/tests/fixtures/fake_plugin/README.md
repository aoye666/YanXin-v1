# fake_plugin（集成测试夹具）

不依赖真实插件二进制，用 Python 3 标准库实现 `SPEC-plugin-system.md` 的 JSON-RPC over UDS 契约。
核心 `spawn_plugin` 按 `--ipc <socket>` 启动 `entry.sh`，`entry.sh` 负责找到 python3 并 exec `fake_plugin.py`。

`manifest.json` 是模板；集成测试复制到临时目录后按用例改写 `id` / `permissions` / `capabilities`。
详细行为开关见 `fake_plugin.py` 顶部注释（`crash_on_start` / `crash_after_init` / `health_status` /
`event_log` / `ready_marker` / `host_log` 等），全部通过 `plugin/init` 的 `config` 传入。
