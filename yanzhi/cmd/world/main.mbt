///|
/// 世界插件 sidecar 可执行入口：`world --ipc <socket>`。
async fn main {
  @sidecar.run_main(@plugin_world.WorldPlugin::new())
}
