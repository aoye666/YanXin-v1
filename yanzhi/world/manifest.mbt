///|
/// 世界插件 manifest（plugin-system 的 manifest schema，见 SPEC-plugin-system）。
///
/// - `apiVersion` 取宿主的 `HOST_API_VERSION`，不写死字符串；
/// - `entry` 按平台声明可执行文件（第一版只发布 Linux x64，Q101）；
/// - 权限最小化：世界事件写记忆桶（`memory.write`）、世界状态落插件存储
///   （`storage.write`）；没有声明 `message.send`，插件不直接发消息。
/// - `consolePages` 声明世界页 iframe（Q100 双轨），页面文件由安装器写到
///   `plugins/yanzhi.world/ui/world.html`，与 `preset` 的页面资源同源。
pub fn build_manifest() -> Json {
  Json::object({
    "id": Json::string("yanzhi.world"),
    "version": Json::string("0.1.0"),
    "apiVersion": Json::string(@plugin-system.HOST_API_VERSION),
    "type": Json::string("native"),
    "entry": Json::object({ "linux-x64": Json::string("bin/world") }),
    "permissions": Json::array([
      Json::string("memory.write"),
      Json::string("storage.write"),
    ]),
    "capabilities": Json::array([
      Json::string("tool"),
      Json::string("event"),
      Json::string("ui"),
    ]),
    "consolePages": Json::array([@preset.world_page_descriptor()]),
    "configSchema": Json::object({
      "type": Json::string("object"),
      "properties": Json::object({
        "tickSeconds": Json::object({
          "type": Json::string("integer"),
          "title": Json::string("tick 间隔（秒）"),
          "description": Json::string(
            "世界一拍的真实秒数，默认 60（Q96：贴真实时间，不做加速）",
          ),
          "default": Json::number(60.0),
          "minimum": Json::number(30.0),
          "maximum": Json::number(86400.0),
        }),
        "worldId": Json::object({
          "type": Json::string("string"),
          "title": Json::string("世界 id"),
          "description": Json::string("记忆按 World 桶隔离，桶的 scope_id 就是它"),
          "default": Json::string("default"),
        }),
        "windowStart": Json::object({
          "type": Json::string("string"),
          "title": Json::string("活动窗口开始"),
          "description": Json::string("HH:MM；窗口外世界安静，留空表示全天"),
          "default": Json::string(""),
        }),
        "windowEnd": Json::object({
          "type": Json::string("string"),
          "title": Json::string("活动窗口结束"),
          "description": Json::string("HH:MM；支持跨夜窗口（如 22:00–06:00）"),
          "default": Json::string(""),
        }),
      }),
    }),
    "enabled": Json::boolean(true),
    "package": Json::string("yanzhi"),
  })
}
