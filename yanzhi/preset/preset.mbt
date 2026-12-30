///|
/// 研心预设插件版本（与 yanzhi 模块版本一致）。
pub const PRESET_VERSION : String = "0.1.0"

///|
/// 研心预设插件 manifest（符合 plugin-system 的 manifest schema）。
///
/// 除 `configSchema` 自动表单外，还声明 `consolePages` 页面元数据：
/// 研志预设总览 + 世界页 iframe（Q100 插件 UI 双轨）。
pub fn build_manifest() -> Json {
  Json::object({
    "id": Json::string("yanzhi.preset"),
    "version": Json::string(PRESET_VERSION),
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
    "consolePages": Json::array(console_pages_manifest()),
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

///|
/// 四模式（Q65 全启用；以 spec 为准，与 agent-engine.builtin_modes 一致）。
pub fn preset_modes() -> Array[String] {
  ["companion", "work", "group", "world"]
}

///|
/// 五组官方插件的 id（与 `yanzhi.package.json` 的 plugins 列表一致）。
pub fn official_plugins() -> Array[String] {
  [
    "yanzhi.world",
    "yanzhi.companion",
    "yanzhi.group",
    "yanzhi.media",
    "yanzhi.preset",
  ]
}

///|
/// 渠道适配器清单（只含协议与配置骨架，不含真实凭据）。
///
/// 主渠道 Milky，备选 QQ 官方 Bot 与 OneBot 11（见 SPEC-yanzhi-agent 的渠道配置骨架）。
pub fn channel_adapters() -> Array[Json] {
  [
    Json::object({
      "id": Json::string("qq-main"),
      "protocol": Json::string("milky"),
      "endpoint": Json::string("ws://127.0.0.1:3001"),
      "key_ref": Json::string("milky-main"),
      "agent": Json::string("yanzhi"),
      "primary": Json::boolean(true),
      "enabled": Json::boolean(true),
    }),
    Json::object({
      "id": Json::string("qq-official"),
      "protocol": Json::string("qq-official"),
      "endpoint": Json::string("wss://api.sgroup.qq.com/websocket"),
      "key_ref": Json::string("qq-official-bot"),
      "agent": Json::string("yanzhi"),
      "primary": Json::boolean(false),
      "enabled": Json::boolean(false),
    }),
    Json::object({
      "id": Json::string("onebot-main"),
      "protocol": Json::string("onebot11"),
      "endpoint": Json::string("ws://127.0.0.1:3001"),
      "key_ref": Json::string("onebot-main"),
      "agent": Json::string("yanzhi"),
      "primary": Json::boolean(false),
      "enabled": Json::boolean(false),
    }),
  ]
}

///|
/// 渠道配置骨架 YAML（全注释，不写真实凭据；由 `agent/channel_seed.mbt` 复用）。
pub fn channel_seed_yaml() -> String {
  "channels:\n" +
  "  accounts:\n" +
  "    # 主渠道：Milky（协议端 LLBot / Milky.Net 等）\n" +
  "    # - id: qq-main\n" +
  "    #   protocol: milky\n" +
  "    #   endpoint: ws://127.0.0.1:3001\n" +
  "    #   key_ref: milky-main        # 密钥名，真实值存 vault，不要写明文\n" +
  "    #   agent: yanzhi\n" +
  "    #   enabled: true\n" +
  "    #\n" +
  "    # 备选：QQ 官方 Bot\n" +
  "    # - id: qq-official\n" +
  "    #   protocol: qq-official\n" +
  "    #   endpoint: wss://api.sgroup.qq.com/websocket\n" +
  "    #   key_ref: qq-official-bot\n" +
  "    #   agent: yanzhi\n" +
  "    #   enabled: false\n" +
  "    #\n" +
  "    # 兼容：OneBot 11\n" +
  "    # - id: onebot-main\n" +
  "    #   protocol: onebot11\n" +
  "    #   endpoint: ws://127.0.0.1:3001\n" +
  "    #   key_ref: onebot-main\n" +
  "    #   agent: yanzhi\n" +
  "    #   enabled: false\n"
}

///|
/// 默认世界模板：房间 + 庭院 + 小研 + 团子（可被 `world.parse_world` 解析）。
pub fn default_world_template() -> Json {
  Json::object({
    "template": Json::string("default"),
    "tick_seconds": Json::number(60.0),
    "places": Json::array([
      Json::object({
        "id": Json::string("home"),
        "name": Json::string("小研的房间"),
        "description": Json::string("一间摆着书桌和软椅的小房间"),
        "neighbors": Json::array([Json::string("garden")]),
      }),
      Json::object({
        "id": Json::string("garden"),
        "name": Json::string("庭院"),
        "description": Json::string("有花草和长椅的小院子"),
        "neighbors": Json::array([Json::string("home")]),
      }),
    ]),
    "entities": Json::array([
      Json::object({
        "id": Json::string("xiaoyan"),
        "name": Json::string("小研"),
        "kind": Json::string("agent"),
        "location": Json::string("home"),
        "description": Json::string("住在房间里的少女"),
      }),
      Json::object({
        "id": Json::string("cat"),
        "name": Json::string("团子"),
        "kind": Json::string("pet"),
        "location": Json::string("home"),
        "description": Json::string("一只爱睡觉的猫"),
      }),
    ]),
  })
}

///|
/// 研心预设整合包（Q91）：四模式 + 五组插件 + 默认世界模板 + 渠道适配器 + 控制台页面。
///
/// 安装器把它写成 `plugins/yanzhi.preset/bundle.json`，验证时据此核对整合包完整性。
pub fn build_bundle() -> Json {
  Json::object({
    "id": Json::string("yanzhi.preset"),
    "version": Json::string(PRESET_VERSION),
    "modes": Json::array(preset_modes().map(fn(item) { Json::string(item) })),
    "plugins": Json::array(
      official_plugins().map(fn(item) { Json::string(item) }),
    ),
    "world": Json::object({
      "template": Json::string("default"),
      "tickSeconds": Json::number(60.0),
      "definition": default_world_template(),
    }),
    "channels": Json::object({
      "adapters": Json::array(channel_adapters()),
      "seed": Json::string(channel_seed_yaml()),
    }),
    "consolePages": Json::array(console_pages_manifest()),
    "consolePageFiles": Json::array(
      console_pages().map(fn(pair) { Json::string(pair.0) }),
    ),
    "persona": Json::object({ "skeletonOnly": Json::boolean(true) }),
  })
}
