///|
/// 世界节奏窗口（分钟为单位，支持跨夜）。
pub struct TickWindow {
  start_minute : Int32
  end_minute : Int32
}

///|
pub fn TickWindow::new(
  start_hour : Int32,
  start_minute : Int32,
  end_hour : Int32,
  end_minute : Int32,
) -> TickWindow {
  {
    start_minute: start_hour * 60 + start_minute,
    end_minute: end_hour * 60 + end_minute,
  }
}

///|
/// 判断某个本地分钟是否在窗口内；start > end 表示跨夜。
pub fn in_window(minute : Int32, window : TickWindow) -> Bool {
  if window.start_minute <= window.end_minute {
    minute >= window.start_minute && minute < window.end_minute
  } else {
    minute >= window.start_minute || minute < window.end_minute
  }
}

///|
/// 世界推进：每 60 秒一拍（Q96），不做游戏加速。
///
/// `tick_ms` 是世界一拍的真实毫秒数（默认 60_000，配置里的 `tickSeconds`）；
/// `state.tick` 是自纪元起的绝对拍序号，所以同一时刻重复调用是幂等的。
/// 返回本次推进的拍数；窗口外不推进（世界安静），窗口按真实时间的本地分钟判断。
pub fn advance(
  state : WorldState,
  now_ms : Double,
  window~ : TickWindow? = None,
  tick_ms~ : Double = 60_000.0,
) -> Int32 {
  // tick 号是 Int32 的绝对拍序号，周期小于 1 秒会溢出，这里兜底。
  let period = if tick_ms < 1_000.0 { 1_000.0 } else { tick_ms }
  let current_tick = (now_ms / period).to_int()
  let minute_of_day = (now_ms / 60_000.0).to_int()
  let minute = (minute_of_day % 1440 + 1440) % 1440
  let allowed = match window {
    Some(value) => in_window(minute, value)
    None => true
  }
  if !allowed {
    return 0
  }
  let delta = current_tick - state.tick
  if delta <= 0 {
    return 0
  }
  state.tick = current_tick
  state.time_ms = now_ms
  delta
}
