///|
/// cron 表达式错误。
pub(all) suberror CronError {
  CronError(message~ : String)
}

///|
fn cron_error(message : String) -> CronError {
  CronError::CronError(message~)
}

///|
/// 解析后的 cron 表达式（五字段）。
///
/// 语义（标准 cron）：
/// - 分 0-59 / 时 0-23 / 日 1-31 / 月 1-12 / 周 0-7（0 与 7 都是周日）
/// - 「日」与「周」**同时受限**时取 **OR**；只有一个受限时取那个
/// - 支持 `*`、`*/n`、`a-b`、`a,b`、`a-b/n`
pub struct Cron {
  minutes : Array[Int32]
  hours : Array[Int32]
  days : Array[Int32]
  months : Array[Int32]
  weekdays : Array[Int32]
  day_restricted : Bool
  weekday_restricted : Bool
}

///|
pub fn Cron::minutes(self : Cron) -> Array[Int32] {
  self.minutes
}

///|
pub fn Cron::hours(self : Cron) -> Array[Int32] {
  self.hours
}

///|
pub fn Cron::days(self : Cron) -> Array[Int32] {
  self.days
}

///|
pub fn Cron::months(self : Cron) -> Array[Int32] {
  self.months
}

///|
pub fn Cron::weekdays(self : Cron) -> Array[Int32] {
  self.weekdays
}

///|
/// 解析单个字段为取值集合。
fn parse_field(
  text : String,
  min : Int32,
  max : Int32,
  name : String,
) -> Array[Int32] raise CronError {
  let result : Array[Int32] = []
  if text == "*" {
    for value in min..<=max {
      result.push(value)
    }
    return result
  }
  for part in text.split(",") {
    let piece = part.trim().to_owned()
    guard piece != "" else { raise cron_error("\{name} 字段有空项") }
    let slash_parts = piece.split("/").collect()
    let (range_text, step) = if slash_parts.length() == 2 {
      let step_value = parse_int(slash_parts[1]) catch {
        _ => raise cron_error("\{name} 步长非法：\{piece}")
      }
      guard step_value > 0 else { raise cron_error("\{name} 步长必须 > 0") }
      (slash_parts[0].to_owned(), step_value)
    } else if slash_parts.length() == 1 {
      (slash_parts[0].to_owned(), 1)
    } else {
      raise cron_error("\{name} 字段格式非法：\{piece}")
    }
    let (low, high) = if range_text == "*" {
      (min, max)
    } else {
      let dash_parts = range_text.split("-").collect()
      if dash_parts.length() == 2 {
        let low = parse_int(dash_parts[0]) catch {
          _ => raise cron_error("\{name} 起点非法：\{range_text}")
        }
        let high = parse_int(dash_parts[1]) catch {
          _ => raise cron_error("\{name} 终点非法：\{range_text}")
        }
        (low, high)
      } else if dash_parts.length() == 1 {
        let value = parse_int(dash_parts[0]) catch {
          _ => raise cron_error("\{name} 取值非法：\{range_text}")
        }
        (value, value)
      } else {
        raise cron_error("\{name} 区间格式非法：\{range_text}")
      }
    }
    guard low >= min && high <= max && low <= high else {
      raise cron_error(
        "\{name} 取值越界：\{low}-\{high}（允许 \{min}-\{max}）",
      )
    }
    let mut value = low
    while value <= high {
      result.push(value)
      value = value + step
    }
  }
  // 去重 + 排序
  result.sort()
  let unique : Array[Int32] = []
  for value in result {
    if unique.length() == 0 || unique[unique.length() - 1] != value {
      unique.push(value)
    }
  }
  unique
}

///|
/// 解析十进制整数（不依赖 `@string` 的 parse，避免额外依赖）。
fn parse_int(text : StringView) -> Int32 raise CronError {
  let trimmed = text.trim()
  guard trimmed.length() > 0 else { raise cron_error("空数字") }
  let mut value = 0
  let mut index = 0
  let mut negative = false
  if trimmed[0] == '-' {
    negative = true
    index = 1
  }
  while index < trimmed.length() {
    let ch = trimmed[index]
    guard ch >= '0' && ch <= '9' else {
      raise cron_error("非法数字：\{trimmed}")
    }
    value = value * 10 + (ch.to_int() - '0'.to_int())
    index = index + 1
  }
  if negative {
    -value
  } else {
    value
  }
}

///|
/// 解析 cron 五字段表达式。
pub fn Cron::parse(expr : String) -> Cron raise CronError {
  let parts = expr.trim().split(" ")
  let fields : Array[String] = []
  for part in parts {
    let piece = part.trim().to_owned()
    if piece != "" {
      fields.push(piece)
    }
  }
  guard fields.length() == 5 else {
    raise cron_error("cron 必须是五字段：\{expr}")
  }
  let minutes = parse_field(fields[0], 0, 59, "分")
  let hours = parse_field(fields[1], 0, 23, "时")
  let days = parse_field(fields[2], 1, 31, "日")
  let months = parse_field(fields[3], 1, 12, "月")
  let raw_weekdays = parse_field(fields[4], 0, 7, "周")
  // 7 归一成 0（周日）
  let weekdays : Array[Int32] = []
  for value in raw_weekdays {
    let normalized = if value == 7 { 0 } else { value }
    if !weekdays.contains(normalized) {
      weekdays.push(normalized)
    }
  }
  {
    minutes,
    hours,
    days,
    months,
    weekdays,
    day_restricted: fields[2] != "*",
    weekday_restricted: fields[4] != "*",
  }
}

///|
/// 公历日期转换（Howard Hinnant 的 civil_from_days）。
fn civil_from_days(z : Int64) -> (Int64, Int64, Int64) {
  let z = z + 719468L
  let era = (if z >= 0L { z } else { z - 146096L }) / 146097L
  let doe = z - era * 146097L
  let yoe = (doe - doe / 1460L + doe / 36524L - doe / 146096L) / 365L
  let y = yoe + era * 400L
  let doy = doe - (365L * yoe + yoe / 4L - yoe / 100L)
  let mp = (5L * doy + 2L) / 153L
  let d = doy - (153L * mp + 2L) / 5L + 1L
  let m = if mp < 10L { mp + 3L } else { mp - 9L }
  (if m <= 2L { y + 1L } else { y }, m, d)
}

///|
/// 把 epoch 毫秒转成本地时间 `(year, month, day, hour, minute, weekday)`。
///
/// `weekday` 用 0=周日 … 6=周六（与 cron 一致）。
pub fn local_parts(
  ms : Double,
  tz_offset_minutes : Int32,
) -> (Int64, Int64, Int64, Int64, Int64, Int64) {
  let total_minutes = (ms / 60000.0).to_int64() + tz_offset_minutes.to_int64()
  let days = total_minutes / 1440L
  let minutes_of_day = total_minutes % 1440L
  let (year, month, day) = civil_from_days(days)
  let hour = minutes_of_day / 60L
  let minute = minutes_of_day % 60L
  // 1970-01-01 是周四（4）
  let weekday = (days + 4L) % 7L
  let normalized_weekday = if weekday < 0L { weekday + 7L } else { weekday }
  (year, month, day, hour, minute, normalized_weekday)
}

///|
/// 判断某毫秒是否命中 cron（分钟粒度）。
pub fn Cron::matches(
  self : Cron,
  ms : Double,
  tz_offset_minutes : Int32,
) -> Bool {
  let (_year, month, day, hour, minute, weekday) = local_parts(
    ms, tz_offset_minutes,
  )
  guard self.minutes.contains(minute.to_int()) else { return false }
  guard self.hours.contains(hour.to_int()) else { return false }
  guard self.months.contains(month.to_int()) else { return false }
  let day_match = self.days.contains(day.to_int())
  let weekday_match = self.weekdays.contains(weekday.to_int())
  if self.day_restricted && self.weekday_restricted {
    day_match || weekday_match
  } else if self.day_restricted {
    day_match
  } else if self.weekday_restricted {
    weekday_match
  } else {
    true
  }
}

///|
/// 找 `from_ms` **之后**（不含）的第一个触发时刻（毫秒）。
///
/// 最多往后找 366 天；找不到返回 `None`（例如 2 月 30 日）。
pub fn Cron::next_after(
  self : Cron,
  from_ms : Double,
  tz_offset_minutes : Int32,
) -> Double? {
  // 从下一分钟开始
  let start_minute = (from_ms / 60000.0).to_int64() + 1L
  let max_minutes = 366L * 24L * 60L
  let mut offset = 0L
  while offset < max_minutes {
    let candidate_minute = start_minute + offset
    let candidate_ms = candidate_minute.to_double() * 60000.0
    if self.matches(candidate_ms, tz_offset_minutes) {
      return Some(candidate_ms)
    }
    offset = offset + 1L
  }
  None
}
