///|
/// 东八区本地时间 → epoch 毫秒。
fn epoch_ms_local(
  year : Int32,
  month : Int32,
  day : Int32,
  hour : Int32,
  minute : Int32,
) -> Double {
  let y = if month <= 2 { year - 1 } else { year }
  let era = (if y >= 0 { y } else { y - 399 }) / 400
  let yoe = y - era * 400
  let mp = if month > 2 { month - 3 } else { month + 9 }
  let doy = (153 * mp + 2) / 5 + day - 1
  let doe = yoe * 365 + yoe / 4 - yoe / 100 + doy
  let days = era * 146097 + doe - 719468
  (
    days.to_double() * 86400.0 +
    hour.to_double() * 3600.0 +
    minute.to_double() * 60.0 -
    480.0 * 60.0
  ) *
  1000.0
}

///|
test "window：正常时段" {
  let window = @scheduler.Window::parse(
    "{\"start\":\"09:00\",\"end\":\"18:00\",\"days\":[1,2,3,4,5]}",
  ) catch {
    _ => fail("解析失败")
  }
  let monday_10 = epoch_ms_local(2026, 1, 5, 10, 0)
  let monday_08 = epoch_ms_local(2026, 1, 5, 8, 0)
  let sunday_10 = epoch_ms_local(2026, 1, 4, 10, 0)
  assert_true(window.contains(monday_10, 480))
  assert_false(window.contains(monday_08, 480))
  assert_false(window.contains(sunday_10, 480))
}

///|
test "window：跨夜" {
  let window = @scheduler.Window::parse(
    "{\"start\":\"22:00\",\"end\":\"06:00\"}",
  ) catch {
    _ => fail("解析失败")
  }
  let midnight = epoch_ms_local(2026, 1, 5, 0, 30)
  let night = epoch_ms_local(2026, 1, 5, 23, 0)
  let noon = epoch_ms_local(2026, 1, 5, 12, 0)
  let six = epoch_ms_local(2026, 1, 5, 6, 0)
  let seven = epoch_ms_local(2026, 1, 5, 7, 0)
  assert_true(window.contains(midnight, 480))
  assert_true(window.contains(night, 480))
  assert_false(window.contains(noon, 480))
  assert_true(window.contains(six, 480))
  assert_false(window.contains(seven, 480))
}

///|
test "window：非法输入" {
  for
    text in [
      "not json", "{}", "{\"start\":\"25:00\",\"end\":\"18:00\"}", "{\"start\":\"09:00\",\"end\":\"18:00\",\"days\":[8]}",
    ] {
    let outcome = try {
      let _ = @scheduler.Window::parse(text) catch { e => raise e }
      "accepted"
    } catch {
      _ => "rejected"
    }
    assert_eq(outcome, "rejected")
  }
}

///|
test "job：interval 的 next_fire" {
  let base = epoch_ms_local(2026, 1, 5, 10, 0)
  let job = @scheduler.Job::new("j1", "间隔", @scheduler.Interval, "60")
  let next = job.next_fire(base, 480) catch { _ => None }
  match next {
    Some(value) => assert_eq(value, base + 60_000.0)
    None => fail("interval 应有下次触发")
  }
}

///|
test "job：once 未来触发、过去返回 None" {
  let base = epoch_ms_local(2026, 1, 5, 10, 0)
  let future = base + 3_600_000.0
  let future_job = @scheduler.Job::new(
    "j2",
    "一次",
    @scheduler.Once,
    future.to_int64().to_string(),
  )
  let next = future_job.next_fire(base, 480) catch { _ => None }
  match next {
    Some(value) => assert_eq(value, future)
    None => fail("once 应有下次触发")
  }
  let past = base - 3_600_000.0
  let past_job = @scheduler.Job::new(
    "j3",
    "过去",
    @scheduler.Once,
    past.to_int64().to_string(),
  )
  let next_past = past_job.next_fire(base, 480) catch { _ => None }
  assert_true(next_past is None)
}

///|
test "job：窗口判定" {
  let job = @scheduler.Job::new(
    "j4",
    "带窗口",
    @scheduler.Interval,
    "60",
    window_json="{\"start\":\"09:00\",\"end\":\"18:00\"}",
  )
  let in_window = epoch_ms_local(2026, 1, 5, 10, 0)
  let out_window = epoch_ms_local(2026, 1, 5, 3, 0)
  assert_true(job.in_window(in_window, 480) catch { _ => false })
  assert_false(job.in_window(out_window, 480) catch { _ => true })
}
