///|
/// 群聊增强插件 manifest（plugin-system 的 manifest schema）。
///
/// - 权限最小化：读渠道消息（`channel.read`）、读写群记忆桶、被动回复走
///   `message.send`（仍受核心治理）；
/// - 触发策略 / 冷却 / 上限 / 白名单 / 免打扰都在配置里，不写死在代码。
pub fn build_manifest() -> Json {
  Json::object({
    "id": Json::string("yanzhi.group"),
    "version": Json::string("0.1.0"),
    "apiVersion": Json::string(@plugin-system.HOST_API_VERSION),
    "type": Json::string("native"),
    "entry": Json::object({ "linux-x64": Json::string("bin/group") }),
    "permissions": Json::array([
      Json::string("channel.read"),
      Json::string("memory.read"),
      Json::string("memory.write"),
      Json::string("message.send"),
    ]),
    "capabilities": Json::array([
      Json::string("tool"),
      Json::string("event"),
    ]),
    "configSchema": Json::object({
      "type": Json::string("object"),
      "properties": Json::object({
        "cooldownMs": Json::object({
          "type": Json::string("integer"),
          "title": Json::string("冷却（毫秒）"),
          "description": Json::string("同一人在同一群的回复间隔"),
          "default": Json::number(3000.0),
          "minimum": Json::number(0.0),
        }),
        "hourlyLimit": Json::object({
          "type": Json::string("integer"),
          "title": Json::string("每群每小时上限"),
          "description": Json::string("超过后本小时不再发言"),
          "default": Json::number(30.0),
          "minimum": Json::number(1.0),
        }),
        "whitelist": Json::object({
          "type": Json::string("array"),
          "title": Json::string("白名单"),
          "description": Json::string("非空时只在名单里的群生效"),
          "items": Json::object({ "type": Json::string("string") }),
        }),
        "blocklist": Json::object({
          "type": Json::string("array"),
          "title": Json::string("黑名单"),
          "description": Json::string("命中的群 / 用户一律不回复"),
          "items": Json::object({ "type": Json::string("string") }),
        }),
        "dndStart": Json::object({
          "type": Json::string("string"),
          "title": Json::string("免打扰开始"),
          "description": Json::string("HH:MM；留空表示不启用免打扰"),
          "default": Json::string(""),
        }),
        "dndEnd": Json::object({
          "type": Json::string("string"),
          "title": Json::string("免打扰结束"),
          "description": Json::string("HH:MM；支持跨夜"),
          "default": Json::string(""),
        }),
      }),
    }),
    "enabled": Json::boolean(true),
    "package": Json::string("yanzhi"),
  })
}
