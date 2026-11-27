///|
/// 追加式文件 sink。
///
/// 文件按天命名：`<base>.<day>.log`；同一天超过 `max_bytes` 时递增序号：
/// `<base>.<day>.<seq>.log`。day 是 Unix 日序号，跨天自动切文件。
pub struct FileSink {
  dir : String
  base_name : String
  max_bytes : Int32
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
) -> FileSink {
  {
    dir,
    base_name,
    max_bytes,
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
