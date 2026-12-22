///|
/// 追加式文件 sink。
///
/// 文件按天命名：`<base>.<day>.log`；同一天超过 `max_bytes` 时递增序号：
/// `<base>.<day>.<seq>.log`。day 是 Unix 日序号，跨天自动切文件。
pub struct FileSink {
  dir : String
  base_name : String
  max_bytes : Int32
  retention_days : Int32
  mut current_path : String
  mut current_day : UInt64
  mut current_size : Int32
  mut seq : Int32
}

///|
pub fn FileSink::new(
  dir : String,
  base_name : String,
  max_bytes~ : Int32 = 104857600,
  retention_days~ : Int32 = 14,
) -> FileSink {
  {
    dir,
    base_name,
    max_bytes,
    retention_days,
    current_path: "",
    current_day: 0UL,
    current_size: 0,
    seq: 0,
  }
}

///|
fn pad2(value : Int32) -> String {
  if value < 10 {
    "0" + value.to_string()
  } else {
    value.to_string()
  }
}

///|
fn day_name(day : UInt64) -> String {
  day.to_string()
}

///|
/// 解析日志文件名里的日序号（纯数字）。非法返回 None。
fn parse_log_day(text : String) -> UInt64? {
  if text == "" {
    return None
  }
  let mut value = 0UL
  for ch in text {
    let code = ch.to_int()
    if code < 48 || code > 57 {
      return None
    }
    value = value * 10UL + (code - 48).to_uint64()
  }
  Some(value)
}

///|
/// 清理超过保留期的当天日志文件（`<base>.<day>[.<seq>].log`）。
/// 保留窗口按「< 当前日 - retention_days」判断：年龄达到 retention_days 天的才删。
async fn FileSink::cleanup_old(self : FileSink, today : UInt64) -> Unit {
  if self.retention_days <= 0 {
    return
  }
  let names = @fs.readdir(self.dir) catch { _ => return }
  let prefix = self.base_name + "."
  let keep = self.retention_days.to_uint64()
  for name in names {
    if !name.has_prefix(prefix) || !name.has_suffix(".log") {
      continue
    }
    let middle = name[prefix.length():name.length() - 4].to_owned()
    let day_text = match middle.find(".") {
      Some(index) => middle[:index].to_owned()
      None => middle
    }
    let day = match parse_log_day(day_text) {
      Some(value) => value
      None => continue
    }
    // 用差值判断，避免 day 很大时 day + keep 溢出。
    if today > day && today - day >= keep {
      @fs.remove(self.dir + "/" + name) catch { _ => () }
    }
  }
}

///|
/// 按当前时间清理过期日志（运行期在每次切文件时自动调用，也供测试/手动维护）。
pub async fn FileSink::cleanup(self : FileSink) -> Unit {
  let today = @env.now() / 86_400_000UL
  self.cleanup_old(today)
}

///|
async fn FileSink::rotate(self : FileSink, day : UInt64) -> Unit {
  let name = self.base_name + "." + day_name(day) + ".log"
  let candidate = self.dir + "/" + name
  let path = if @fs.exists(candidate) {
    self.seq = self.seq + 1
    self.dir +
    "/" +
    self.base_name +
    "." +
    day_name(day) +
    "." +
    pad2(self.seq) +
    ".log"
  } else {
    self.seq = 0
    candidate
  }
  self.current_path = path
  self.current_day = day
  self.current_size = 0
}

///|
pub async fn FileSink::write(self : FileSink, line : String) -> Unit {
  let data = @utf8.encode(line + "\n")
  let day = @env.now() / 86_400_000UL
  if self.current_path == "" ||
    day != self.current_day ||
    self.current_size + data.length() > self.max_bytes {
    self.rotate(day)
    self.cleanup_old(day)
  }
  @fs.write_file(
    self.current_path,
    data,
    append=true,
    create_mode=@fs.CreateMode::OpenOrCreate,
    permission=448,
  )
  self.current_size = self.current_size + data.length()
}

///|
pub fn FileSink::current_path(self : FileSink) -> String {
  self.current_path
}
