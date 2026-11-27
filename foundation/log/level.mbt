///|
/// 日志级别。数值越小越严重，过滤时用 `priority <= threshold`。
pub(all) enum LogLevel {
  Trace
  Debug
  Info
  Warn
  Error
  Fatal
}

///|
pub fn LogLevel::priority(self : LogLevel) -> Int32 {
  match self {
    Trace => 0
    Debug => 1
    Info => 2
    Warn => 3
    Error => 4
    Fatal => 5
  }
}

///|
pub fn LogLevel::to_string(self : LogLevel) -> String {
  match self {
    Trace => "TRACE"
    Debug => "DEBUG"
    Info => "INFO"
    Warn => "WARN"
    Error => "ERROR"
    Fatal => "FATAL"
  }
}

///|
pub fn LogLevel::parse(value : String) -> LogLevel? {
  let upper : String = "\{value.trim()}"
  match upper.to_upper() {
    "TRACE" => Some(Trace)
    "DEBUG" => Some(Debug)
    "INFO" => Some(Info)
    "WARN" | "WARNING" => Some(Warn)
    "ERROR" => Some(Error)
    "FATAL" => Some(Fatal)
    _ => None
  }
}

///|
pub fn default_log_level() -> LogLevel {
  Info
}
