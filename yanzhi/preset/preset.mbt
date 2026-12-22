///|
/// 研心预设插件 manifest（符合 plugin-system 的 manifest schema）。
pub fn build_manifest() -> Json {
  Json::object({
    "id": Json::string("yanzhi.preset"),
    "version": Json::string("0.1.0"),
    "apiVersion": Json::string(@plugin-system.HOST_API_VERSION),
    "type": Json::string("native"),
    "entry": Json::object({ "linux-x64": Json::string("bin/preset") }),
    "permissions": Json::array([
      Json::string("memory.read"),
      Json::string("memory.write"),
      Json::string("message.send"),
      Json::string("channel.read"),
    ]),
    "capabilities": Json::array([
      Json::string("tool"),
      Json::string("event"),
      Json::string("ui"),
    ]),
    "configSchema": Json::object({
      "type": Json::string("object"),
      "properties": Json::object({
        "worldTemplate": Json::object({
          "type": Json::string("string"),
          "title": Json::string("默认世界模板"),
          "description": Json::string("研志整合包安装时使用的世界模板"),
          "default": Json::string("default"),
        }),
        "primaryChannel": Json::object({
          "type": Json::string("string"),
          "title": Json::string("主渠道适配器"),
          "description": Json::string("milky / qq-official / onebot11"),
          "default": Json::string("milky"),
        }),
        "defaultTickSeconds": Json::object({
          "type": Json::string("integer"),
          "title": Json::string("世界 tick 秒数"),
          "description": Json::string("默认 60；Q96 贴真实时间，不做加速"),
          "default": Json::number(60.0),
        }),
      }),
    }),
    // 与其余官方插件对齐：安装器写进 plugins/<id>/manifest.json 后，
    // 控制台靠 enabled 判断默认启停状态。
    "enabled": Json::boolean(true),
    "package": Json::string("yanzhi"),
  })
}

///|
/// 人格文件骨架（只给说明，不预置人格内容，Q81-Q83）。
pub fn persona_skeleton() -> Array[(String, String)] {
  [
    (
      "AGENTS.md", "# AGENTS.md\n\n（由 Agent 通过 boot.md 对话初始化后填写；不要预置人格。）\n",
    ),
    (
      "SOUL.md", "# SOUL.md\n\n（由 Agent 通过 boot.md 对话初始化后填写；不要预置人格。）\n",
    ),
    (
      "USER.md", "# USER.md\n\n（由 Agent 通过 boot.md 对话初始化后填写。）\n",
    ),
    (
      "boot.md", "# 初始化引导\n\n请和用户对话，完成后由 Agent 填写三份 md 并销毁本文件。\n",
    ),
  ]
}

///|
/// boot.md 是否应被销毁（初始化完成后）。
pub fn should_destroy_boot(boot_completed : Bool) -> Bool {
  boot_completed
}
