///|
test "cron：全通配" {
  let cron = @scheduler.Cron::parse("* * * * *") catch {
    _ => fail("解析失败")
  }
  assert_eq(cron.minutes().length(), 60)
  assert_eq(cron.hours().length(), 24)
}

///|
test "cron：时段 + 星期" {
  let cron = @scheduler.Cron::parse("*/15 9-18 * * 1-5") catch {
    _ => fail("解析失败")
  }
  assert_eq(cron.minutes().length(), 4) // 0,15,30,45
  assert_eq(cron.hours().length(), 10) // 9..18
  assert_eq(cron.weekdays().length(), 5) // 1..5
}

///|
test "cron：列表与步长" {
  let cron = @scheduler.Cron::parse("0,30 8,20 * * *") catch {
    _ => fail("解析失败")
  }
  assert_eq(cron.minutes().length(), 2)
  assert_eq(cron.hours().length(), 2)
}

///|
test "cron：非法表达式" {
  for expr in ["", "* * * *", "* * * * * *", "60 * * * *", "* 24 * * *"] {
    let outcome = try {
      let _ = @scheduler.Cron::parse(expr) catch { e => raise e }
      "accepted"
    } catch {
      _ => "rejected"
    }
    assert_eq(outcome, "rejected")
  }
}

///|
test "cron：周日 7 归一成 0" {
  let cron = @scheduler.Cron::parse("0 0 * * 7") catch {
    _ => fail("解析失败")
  }
  assert_eq(cron.weekdays().length(), 1)
  assert_eq(cron.weekdays()[0], 0)
}

///|
/// 东八区 2026-01-01 00:00:00 的 epoch 毫秒。
fn epoch_ms(
  year : Int32,
  month : Int32,
  day : Int32,
  hour : Int32,
  minute : Int32,
) -> Double {
  // 用 civil_from_days 的逆运算（days_from_civil）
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
    minute.to_double() * 60.0
  ) *
  1000.0
}

///|
test "cron：本地时间分解" {
  // 东八区 2026-01-01 09:30 = UTC 2026-01-01 01:30
  let ms = epoch_ms(2026, 1, 1, 1, 30)
  let (year, month, day, hour, minute, _weekday) = @scheduler.local_parts(
    ms, 480,
  )
  assert_eq(year, 2026L)
  assert_eq(month, 1L)
  assert_eq(day, 1L)
  assert_eq(hour, 9L)
  assert_eq(minute, 30L)
}

///|
test "cron：next_after 找下一分钟" {
  let cron = @scheduler.Cron::parse("30 9 * * *") catch {
    _ => fail("解析失败")
  }
  // 从 2026-01-01 09:00 开始，下一次应是 09:30
  let from = epoch_ms(2026, 1, 1, 1, 0) // UTC 01:00 = 本地 09:00
  let next = cron.next_after(from, 480) catch { _ => fail("计算失败") }
  match next {
    Some(value) => {
      let (_y, _m, _d, hour, minute, _w) = @scheduler.local_parts(value, 480)
      assert_eq(hour, 9L)
      assert_eq(minute, 30L)
    }
    None => fail("应找到下一次触发")
  }
}

///|
test "cron：next_after 跨天" {
  let cron = @scheduler.Cron::parse("0 9 * * *") catch {
    _ => fail("解析失败")
  }
  // 从 2026-01-01 10:00（本地）开始，下一次应是 01-02 09:00
  let from = epoch_ms(2026, 1, 1, 2, 0) // UTC 02:00 = 本地 10:00
  let next = cron.next_after(from, 480) catch { _ => fail("计算失败") }
  match next {
    Some(value) => {
      let (_y, _m, day, hour, minute, _w) = @scheduler.local_parts(value, 480)
      assert_eq(day, 2L)
      assert_eq(hour, 9L)
      assert_eq(minute, 0L)
    }
    None => fail("应找到下一次触发")
  }
}

///|
test "cron：matches 命中与不命中" {
  let cron = @scheduler.Cron::parse("30 9 * * *") catch {
    _ => fail("解析失败")
  }
  let hit = epoch_ms(2026, 1, 1, 1, 30) // 本地 09:30
  let miss = epoch_ms(2026, 1, 1, 1, 31) // 本地 09:31
  assert_true(cron.matches(hit, 480))
  assert_false(cron.matches(miss, 480))
}
