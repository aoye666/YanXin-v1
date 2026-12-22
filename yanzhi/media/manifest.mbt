///|
/// 媒体插件 manifest（plugin-system 的 manifest schema）。
///
/// - 权限最小化：读渠道消息（收图 / 收语音）、发消息（发表情包 / 回描述）；
/// - 图片理解只请求核心的 `llm-gateway`，插件自己不需要出网权限；
/// - 明确不做图像生成（Q102）。
pub fn build_manifest() -> Json {
  Json::object({
    "id": Json::string("yanzhi.media"),
    "version": Json::string("0.1.0"),
    "apiVersion": Json::string(@plugin-system.HOST_API_VERSION),
    "type": Json::string("native"),
    "entry": Json::object({ "linux-x64": Json::string("bin/media") }),
    "permissions": Json::array([
      Json::string("channel.read"),
      Json::string("message.send"),
    ]),
    "capabilities": Json::array([
      Json::string("tool"),
      Json::string("event"),
    ]),
    "configSchema": Json::object({
      "type": Json::string("object"),
      "properties": Json::object({
        "visionModel": Json::object({
          "type": Json::string("string"),
          "title": Json::string("视觉模型"),
          "description": Json::string("交给 llm-gateway 的视觉模型名"),
          "default": Json::string("default"),
        }),
        "stickerDir": Json::object({
          "type": Json::string("string"),
          "title": Json::string("表情包目录"),
          "description": Json::string("本地表情包资源目录"),
          "default": Json::string("stickers"),
        }),
      }),
    }),
    "enabled": Json::boolean(true),
    "package": Json::string("yanzhi"),
  })
}
