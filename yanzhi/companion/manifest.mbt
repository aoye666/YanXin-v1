///|
/// 陪伴插件 manifest（plugin-system 的 manifest schema）。
///
/// - 权限最小化：读写记忆（情绪 / 日记 / 关系）、写插件存储（`emotion.yml`）、
///   主动消息只请求（`message.send`，频率 / 免打扰 / 配额由核心治理，Q97）；
/// - 不声明 `channel.read`：陪伴插件消费的是记忆与事件，不直接读渠道消息。
pub fn build_manifest() -> Json {
  Json::object({
    "id": Json::string("yanzhi.companion"),
    "version": Json::string("0.1.0"),
    "apiVersion": Json::string(@plugin-system.HOST_API_VERSION),
    "type": Json::string("native"),
    "entry": Json::object({ "linux-x64": Json::string("bin/companion") }),
    "permissions": Json::array([
      Json::string("memory.read"),
      Json::string("memory.write"),
      Json::string("message.send"),
      Json::string("storage.write"),
    ]),
    "capabilities": Json::array([
      Json::string("tool"),
      Json::string("event"),
    ]),
    "configSchema": Json::object({
      "type": Json::string("object"),
      "properties": Json::object({
        "proactiveEnabled": Json::object({
          "type": Json::string("boolean"),
          "title": Json::string("启用主动消息"),
          "description": Json::string("只表示插件愿意请求；发不发仍由核心治理"),
          "default": Json::boolean(true),
        }),
        "diaryTime": Json::object({
          "type": Json::string("string"),
          "title": Json::string("日记时间"),
          "description": Json::string("每天写日记的时刻（HH:MM）"),
          "default": Json::string("23:00"),
        }),
        "emotionFile": Json::object({
          "type": Json::string("string"),
          "title": Json::string("情绪存档文件"),
          "description": Json::string("插件存储里的文件名（情绪长期持久化）"),
          "default": Json::string("emotion.yml"),
        }),
      }),
    }),
    "enabled": Json::boolean(true),
    "package": Json::string("yanzhi"),
  })
}
