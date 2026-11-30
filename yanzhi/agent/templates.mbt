///|
/// 人格骨架文件（只给说明，不含任何人格内容）。
pub fn persona_files() -> Array[(String, String)] {
  [
    (
      "AGENTS.md",
      "# AGENTS.md\n\n" +
      "> 骨架文件。人格与工作准则由 boot.md 对话初始化后写入，不要预置内容。\n" +
      "> 参考结构：身份 / 语气 / 边界 / 工具使用偏好。\n",
    ),
    (
      "SOUL.md",
      "# SOUL.md\n\n" +
      "> 骨架文件。内心独白与情绪基调由 boot.md 对话初始化后写入。\n",
    ),
    (
      "USER.md",
      "# USER.md\n\n" +
      "> 骨架文件。用户画像（称呼 / 偏好 / 边界 / 重要日期）由 boot.md 对话初始化后写入。\n",
    ),
  ]
}

///|
/// boot.md 内容：初始化提问清单（对话式，不预置答案）。
pub fn boot_content() -> String {
  "# boot.md — 初始化引导\n\n" +
  "请与用户完成以下初始化，然后把结果写入 AGENTS.md / SOUL.md / USER.md，\n" +
  "完成后删除本文件（不要再加载）。\n\n" +
  "## 步骤\n" +
  "1. 询问用户希望你如何称呼他 / 她。\n" +
  "2. 询问你希望以什么身份与语气相处（写进 AGENTS.md）。\n" +
  "3. 询问用户的偏好、忌讳与边界（写进 USER.md）。\n" +
  "4. 与用户一起确认你的内心基调（写进 SOUL.md）。\n" +
  "5. 回读三份文件的关键点请用户确认。\n" +
  "6. 确认后删除 boot.md。\n\n" +
  "## 注意\n" +
  "- 不要编造用户信息；没问到的留空。\n" +
  "- 不要在这里写入任何预设人格模板。\n"
}

///|
/// 世界模板 YAML（可被 world 插件解析的 JSON 形式更直接，先用 JSON 快照）。
pub fn world_template_json() -> Json {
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
/// 渠道配置骨架（全注释，不写真实凭据）。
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
