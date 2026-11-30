///|
/// 群聊防刷屏配置。
pub struct ModerationConfig {
  cooldown_ms : Double
  hourly_limit : Int32
  whitelist : Array[String]
  blocklist : Array[String]
}

///|
pub fn ModerationConfig::new(
  cooldown_ms~ : Double = 3000.0,
  hourly_limit~ : Int32 = 30,
  whitelist~ : Array[String] = [],
  blocklist~ : Array[String] = [],
) -> ModerationConfig {
  { cooldown_ms, hourly_limit, whitelist, blocklist, }
}

///|
/// 防刷屏状态。
pub struct ModerationState {
  last_reply_ms : Map[String, Double]
  hourly_counts : Map[String, Int32]
  last_contents : Map[String, String]
}

///|
pub fn ModerationState::new() -> ModerationState {
  { last_reply_ms: Map([]), hourly_counts: Map([]), last_contents: Map([]), }
}

///|
/// 是否允许回复。`group_id` 用于隔离计数；`user_id` 用于冷却。
pub fn allow(
  state : ModerationState,
  config : ModerationConfig,
  group_id : String,
  user_id : String,
  content : String,
  now_ms : Double,
) -> Bool {
  if config.blocklist.contains(user_id) || config.blocklist.contains(group_id) {
    return false
  }
  let key = group_id + ":" + user_id
  // 冷却
  match state.last_reply_ms.get(key) {
    Some(last) => if now_ms - last < config.cooldown_ms { return false }
    None => ()
  }
  // 每小时上限（按群）
  let count = match state.hourly_counts.get(group_id) {
    Some(value) => value
    None => 0
  }
  if count >= config.hourly_limit {
    return false
  }
  // 重复内容抑制
  match state.last_contents.get(group_id) {
    Some(last) => if last == content && content != "" { return false }
    None => ()
  }
  true
}

///|
/// 记录一次成功回复。
pub fn record_reply(
  state : ModerationState,
  group_id : String,
  user_id : String,
  content : String,
  now_ms : Double,
) -> Unit {
  let key = group_id + ":" + user_id
  state.last_reply_ms[key] = now_ms
  let count = match state.hourly_counts.get(group_id) {
    Some(value) => value + 1
    None => 1
  }
  state.hourly_counts[group_id] = count
  state.last_contents[group_id] = content
}

///|
/// 重置某个群的每小时计数（由调度器每小时调用）。
pub fn reset_hourly(state : ModerationState, group_id : String) -> Unit {
  state.hourly_counts[group_id] = 0
}
