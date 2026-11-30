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
/// 返回本次推进的拍数；窗口外不推进（世界安静）。
pub fn advance(
  state : WorldState,
  now_ms : Double,
  window~ : TickWindow? = None,
) -> Int32 {
  let current_tick = (now_ms / 60_000.0).to_int()
  let minute = (current_tick % 1440 + 1440) % 1440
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
