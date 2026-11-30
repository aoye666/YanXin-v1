///|
/// 群聊触发配置。
pub struct TriggerConfig {
  at_always : Bool
  keywords : Array[String]
  random_percent : Int32
}

///|
pub fn TriggerConfig::new(
  at_always~ : Bool = true,
  keywords~ : Array[String] = [],
  random_percent~ : Int32 = 20,
) -> TriggerConfig {
  { at_always, keywords, random_percent, }
}

///|
/// 触发判定：@ 必回 → 关键词命中 → 随机参与。
///
/// `seed` 用于可测试的伪随机（实际调用传入时间戳 / 消息 id 的哈希）。
pub fn should_reply(
  config : TriggerConfig,
  content : String,
  is_at : Bool,
  seed : Int32,
) -> Bool {
  if is_at && config.at_always {
    return true
  }
  for keyword in config.keywords {
    if keyword != "" && content.contains(keyword) {
      return true
    }
  }
  let bucket = (seed % 100 + 100) % 100
  bucket < config.random_percent
}
