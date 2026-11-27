///|
/// 窗口错误。
pub(all) suberror WindowError {
  WindowError(message~ : String)
}

///|
fn window_error(message : String) -> WindowError {
  WindowError::WindowError(message~)
}

///|
/// 开放窗口：`start`–`end`（本地时间，分钟粒度）+ 可选星期过滤。
///
/// - `start > end` 表示**跨夜**（如 `22:00`–`06:00`）。
/// - `days` 用 ISO 周几（1=周一 … 7=周日）；空表示每天。
/// - 窗口只做**判定**：到点但不在窗口内时，调度器**跳过**该次触发。
pub struct Window {
  start_minutes : Int32
  end_minutes : Int32
  days : Array[Int32]
}

///|
pub fn Window::start_minutes(self : Window) -> Int32 {
  self.start_minutes
}

///|
pub fn Window::end_minutes(self : Window) -> Int32 {
  self.end_minutes
}

///|
pub fn Window::days(self : Window) -> Array[Int32] {
  self.days
}

///|
/// 解析 `HH:MM` 为分钟数。
fn parse_hhmm(text : StringView) -> Int32 raise WindowError {
  let trimmed = text.trim()
  let parts = trimmed.split(":").collect()
  guard parts.length() == 2 else {
    raise window_error("时间格式必须是 HH:MM：\{trimmed}")
  }
  let hour = parse_int(parts[0]) catch {
    _ => raise window_error("小时非法：\{trimmed}")
  }
  let minute = parse_int(parts[1]) catch {
    _ => raise window_error("分钟非法：\{trimmed}")
  }
  guard hour >= 0 && hour <= 23 else {
    raise window_error("小时越界：\{hour}")
  }
  guard minute >= 0 && minute <= 59 else {
    raise window_error("分钟越界：\{minute}")
  }
  hour * 60 + minute
}

///|
/// 从 JSON 文本解析窗口。
pub fn Window::parse(json_text : String) -> Window raise WindowError {
  let value = @json.parse(json_text) catch {
    _ => raise window_error("窗口不是合法 JSON")
  }
  let map = match value {
    Object(map) => map
    _ => raise window_error("窗口顶层必须是对象")
  }
  let start = match map.get("start") {
    Some(String(text)) => parse_hhmm(text)
    _ => raise window_error("窗口缺少 start")
  }
  let end = match map.get("end") {
    Some(String(text)) => parse_hhmm(text)
    _ => raise window_error("窗口缺少 end")
  }
  let days : Array[Int32] = []
  match map.get("days") {
    Some(Array(items)) =>
      for item in items {
        match item {
          Number(value, ..) => {
            let day = value.to_int()
            guard day >= 1 && day <= 7 else {
              raise window_error("星期越界：\{day}（1–7）")
            }
            days.push(day)
          }
          _ => raise window_error("days 必须全是数字")
        }
      }
    Some(Null) | None => ()
    Some(_) => raise window_error("days 必须是数组")
  }
  { start_minutes: start, end_minutes: end, days, }
}

///|
/// 判断某毫秒是否落在窗口内。
pub fn Window::contains(
  self : Window,
  ms : Double,
  tz_offset_minutes : Int32,
) -> Bool {
  let (_year, _month, _day, hour, minute, weekday) = local_parts(
    ms, tz_offset_minutes,
  )
  let minutes_of_day = hour.to_int() * 60 + minute.to_int()
  // 星期：cron 的 0=周日 → ISO 7=周日
  let iso_weekday = if weekday == 0L { 7 } else { weekday.to_int() }
  guard self.days.length() == 0 || self.days.contains(iso_weekday) else {
    return false
  }
  if self.start_minutes <= self.end_minutes {
    minutes_of_day >= self.start_minutes && minutes_of_day <= self.end_minutes
  } else {
    // 跨夜
    minutes_of_day >= self.start_minutes || minutes_of_day <= self.end_minutes
  }
}
