///|
/// 真实时间（毫秒，自纪元起）。世界的拍子贴的是真实时间，不做游戏加速（Q96）。
pub fn wall_clock_ms() -> Double {
  @env.now().to_double()
}

///|
/// 距下一拍还有多少毫秒：把拍点对齐到真实时间的整拍边界。
///
/// 对齐后即使某次回调慢了，下一拍也仍在整拍上，不会累积漂移；
/// 周期小于 1 秒会兜底成 1 秒（`state.tick` 是 Int32 的绝对拍序号）。
pub fn next_tick_delay(now_ms : Double, tick_ms : Double) -> Int32 {
  let period = if tick_ms < 1_000.0 { 1_000.0 } else { tick_ms }
  let remainder = now_ms - (now_ms / period).floor() * period
  let delay = period - remainder
  if delay < 1.0 {
    1
  } else {
    delay.to_int()
  }
}

///|
/// 本地拍驱动：按真实时间每 `tick_ms` 在整拍边界调用一次 `on_tick`。
///
/// 这是插件自己的时钟，**不走核心的 `event/dispatch`**（那条路已经砍掉）。
/// `on_tick` 是 `noraise` 的：需要容错的地方在回调里自己兜住，循环本身
/// 不吞错（任务抛错等于插件崩溃，核心按退避重启）。
///
/// `iterations = 0` 表示无限循环（生产用）；测试传正整数限定次数。
pub async fn tick_loop(
  tick_ms : Double,
  on_tick : async (Double) -> Unit noraise,
  iterations~ : Int32 = 0,
) -> Unit {
  let mut count = 0
  while iterations <= 0 || count < iterations {
    @async.sleep(next_tick_delay(wall_clock_ms(), tick_ms))
    on_tick(wall_clock_ms())
    count = count + 1
  }
}
