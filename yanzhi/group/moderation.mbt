///|
/// 群聊防刷屏配置。
///
/// - `whitelist`：非空时只在名单里的群 / 用户生效；
/// - `blocklist`：命中的群 / 用户一律不回复；
/// - `dnd`：是否启用免打扰（默认关闭）；
/// - `dnd_start_minute` / `dnd_end_minute`：免打扰时段（一天内的分钟数），
///   `dnd=true` 且两个都 >= 0 才生效；`start > end` 表示跨夜。
pub struct ModerationConfig {
  cooldown_ms : Double
  hourly_limit : Int32
  whitelist : Array[String]
  blocklist : Array[String]
  dnd : Bool
  dnd_start_minute : Int32
  dnd_end_minute : Int32
}

///|
pub fn ModerationConfig::new(
  cooldown_ms~ : Double = 3000.0,
  hourly_limit~ : Int32 = 30,
  whitelist~ : Array[String] = [],
  blocklist~ : Array[String] = [],
  dnd~ : Bool = false,
  dnd_start_minute~ : Int32 = -1,
  dnd_end_minute~ : Int32 = -1,
) -> ModerationConfig {
  {
    cooldown_ms,
    hourly_limit,
    whitelist,
    blocklist,
    dnd,
    dnd_start_minute,
    dnd_end_minute,
  }
}

///|
/// 毫秒时间戳 → 当天第几分钟（0–1439）。
fn minute_of_day(now_ms : Double) -> Int32 {
  let minute = (now_ms / 60_000.0).to_int()
  (minute % 1440 + 1440) % 1440
}

///|
/// 当前是否在免打扰时段内（未启用或未配置免打扰时永远 false，跨夜窗口支持）。
pub fn in_dnd(config : ModerationConfig, now_ms : Double) -> Bool {
  guard config.dnd && config.dnd_start_minute >= 0 && config.dnd_end_minute >= 0 else {
    return false
  }
  let minute = minute_of_day(now_ms)
  if config.dnd_start_minute <= config.dnd_end_minute {
    minute >= config.dnd_start_minute && minute < config.dnd_end_minute
  } else {
    minute >= config.dnd_start_minute || minute < config.dnd_end_minute
  }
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
  // 白名单：非空时只在名单里的群 / 用户生效
  if config.whitelist.length() > 0 &&
    !config.whitelist.contains(group_id) &&
    !config.whitelist.contains(user_id) {
    return false
  }
  // 免打扰时段（start > end 时跨夜）
  if in_dnd(config, now_ms) {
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
