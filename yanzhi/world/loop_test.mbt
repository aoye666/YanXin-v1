///|
test "world tick：下一拍对齐真实时间的整拍边界" {
  // 60s 一拍：在 60.5s 时刻，离下一拍还有 59.5s
  assert_eq(@world.next_tick_delay(60_500.0, 60_000.0), 59_500)
  // 正好在拍点上：下一拍是完整一拍之后
  assert_eq(@world.next_tick_delay(120_000.0, 60_000.0), 60_000)
  // 周期小于 1s 兜底成 1s
  assert_eq(@world.next_tick_delay(2_500.0, 200.0), 500)
}

///|
test "world tick：advance 贴真实时间、幂等、周期可配" {
  let state = @world.default_world()
  // 30s 一拍：120s 时刻 = 第 4 拍
  assert_eq(@world.advance(state, 120_000.0, tick_ms=30_000.0), 4)
  assert_eq(state.tick, 4)
  // 同一时刻重复推进是幂等的
  assert_eq(@world.advance(state, 120_000.0, tick_ms=30_000.0), 0)
  assert_eq(@world.advance(state, 149_999.0, tick_ms=30_000.0), 0)
  // 过了拍点才推进
  assert_eq(@world.advance(state, 150_000.0, tick_ms=30_000.0), 1)
  assert_eq(state.tick, 5)
  // 窗口按真实分钟判断，和 tick 周期无关（10:00 在 09-18 窗口内）
  let window = @world.TickWindow::new(9, 0, 18, 0)
  let nine_window = @world.advance(
    state,
    10 * 3_600_000.0,
    window=Some(window),
    tick_ms=30_000.0,
  )
  assert_true(nine_window > 0)
  let night_state = @world.default_world()
  // 20:00 在窗口外：不推进
  assert_eq(
    @world.advance(
      night_state,
      20 * 3_600_000.0,
      window=Some(window),
      tick_ms=30_000.0,
    ),
    0,
  )
  assert_eq(night_state.tick, 0)
}

///|
async test "world tick：tick_loop 按真实时间驱动回调（两拍）" {
  let state = @world.default_world()
  let seen : Array[Double] = []
  @world.tick_loop(
    1_000.0,
    async fn(now_ms) noraise {
      let _ = @world.advance(state, now_ms, tick_ms=1_000.0)
      seen.push(now_ms)
    },
    iterations=2,
  )
  assert_eq(seen.length(), 2)
  assert_true(seen[1] >= seen[0])
  assert_true(state.tick > 0)
  // 同一时刻再推进是幂等的
  assert_eq(@world.advance(state, seen[1], tick_ms=1_000.0), 0)
}
