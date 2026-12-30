# plugin-system SDK / 事件 / configSchema 接线说明

## P3：MoonBit 插件 SDK（`sdk.mbt`）

插件作者依赖 `aoye/yanxin/plugin-system`，写独立 native sidecar：

```moonbit
async fn main() {
  let sdk = @plugin-system.PluginSdk::new()
  sdk.register_tool(
    @plugin-system.SdkToolSpec::new("echo", "回显", risk~="read"),
    async fn(_name, args) { args },
  )
  sdk.register_event("message", async fn(_event, data) {
    let _ = sdk.host_log("info", "收到：\{data.stringify()}") catch { _ => () }
  })
  match @plugin-system.socket_path_arg() {
    Some(path) => sdk.serve(path) catch { _ => () }
    None => ()
  }
}
```

核心 `spawn_plugin` 以 `--ipc <socket>` 启动插件；SDK bind UDS、等核心连上，
处理 `plugin/init|start|stop|health`、`tool/list`、`tool/call`、`event/dispatch`，
并提供 `host_call` / `host_log` / `host_storage_get|set` / `host_message_send` /
`host_memory_recall|write` 六个宿主能力调用。请求 id 与核心分段（`PLUGIN_ID_BASE`），
双向并发不串。

## P4：`event/dispatch` 订阅注册与推送（`event.mbt`）

```moonbit
let bus = @plugin-system.EventBus::new()
bus.subscribe(manifest, "message")   // 需 manifest 声明 "event" 能力，否则 PermissionError
bus.subscribe(manifest, "*")         // 通配订阅
let report = @plugin-system.publish_event(bus, "message", data)
// report.delivered() / report.failed()；运行中进程取自 supervisor.live_plugins_snapshot()
```

生产接线点：核心在 `plugin/init` 完成后，按插件 `config.events`（或 manifest 的
`capabilities` 含 `event` 且配置订阅列表）调用 `bus.subscribe`；
在消息到达时调 `publish_event`，失败逐插件留痕带 `plugin_id` 前缀，不中断核心。

## P6：`configSchema` 消费接口（`config_schema.mbt`）

- `config_schema_form_json(manifest)` → `{fields:[{key,label,type,required,description,enum,default?}], required:[...]}`，供 `web-console` 自动生成配置表单。
- `config_schema_fields(manifest)` → 排序后的 `ConfigField` 数组。
- `validate_plugin_config(manifest, config)` → `plugin/init` 前校验必填项、类型（`string`/`number`/`integer`/`boolean`/`object`/`array`）与枚举值，不合法抛 `ConfigError`。

注：`plugins` 表目前未存 `config_schema` 列，`list_plugins` 返回的 manifest 该项为空；
`scan_plugins`（读磁盘 `manifest.json`）拿到的是完整 schema。若面板要从数据库列展示，
需增加 `plugin_system` 迁移 3（`ALTER TABLE plugins ADD COLUMN config_schema ...`）并更新注册/查询 SQL。

## P10：假插件夹具

`tests/fixtures/fake_plugin/` 下 `entry.sh` + `fake_plugin.py` + `manifest.json`，
行为通过 `plugin/init` 的 `config` 控制（崩溃、延迟、健康状态、事件日志、host/log 等），
供 `fake_plugin_test.mbt` 跑完整生命周期 / 崩溃恢复 / blue-green 重载集成测试。
