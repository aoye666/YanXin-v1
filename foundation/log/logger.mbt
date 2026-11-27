///|
/// 内存 sink：测试和本地诊断用。
pub struct MemorySink {
  lines : Array[String]
}

///|
pub fn MemorySink::new() -> MemorySink {
  { lines: [], }
}

///|
pub fn MemorySink::lines(self : MemorySink) -> Array[String] {
  self.lines.copy()
}

///|
pub(all) enum LogSink {
  Console
  Memory(MemorySink)
  File(FileSink)
}

///|
/// 结构化 logger。级别判断先看模块覆盖，再看全局阈值。
pub struct Logger {
  name : String
  mut level : LogLevel
  module_levels : Map[String, LogLevel]
  sink : LogSink
}

///|
pub fn Logger::new(name : String, sink~ : LogSink = Console) -> Logger {
  { name, level: default_log_level(), module_levels: Map([]), sink, }
}

///|
pub fn Logger::set_level(self : Logger, level : LogLevel) -> Unit {
  self.level = level
}

///|
pub fn Logger::set_module_level(
  self : Logger,
  module_name : String,
  level : LogLevel,
) -> Unit {
  self.module_levels[module_name] = level
}

///|
fn Logger::effective_level(self : Logger, module_name : String) -> LogLevel {
  match self.module_levels.get(module_name) {
    Some(level) => level
    None => self.level
  }
}

///|
async fn Logger::write_line(self : Logger, line : String) -> Unit {
  match self.sink {
    Console => println(line)
    Memory(memory) => memory.lines.push(line)
    File(file) => file.write(line)
  }
}

///|
/// 写入一条日志记录；低于当前模块阈值时直接丢弃。
pub async fn Logger::write(self : Logger, record : LogRecord) -> Unit {
  if record.level.priority() <
    self.effective_level(record.module_name).priority() {
    return
  }
  let line = record.to_jsonl()
  self.write_line(line)
}

///|
pub async fn Logger::log(
  self : Logger,
  level : LogLevel,
  module_name : String,
  message : String,
  category~ : String = "",
  event~ : String = "",
  metadata~ : Json = Json::null(),
) -> Unit {
  let record = LogRecord::new(
    level~,
    module_name~,
    message~,
    category~,
    process=self.name,
    event~,
    metadata~,
  )
  self.write(record)
}

///|
pub async fn Logger::trace(
  self : Logger,
  module_name : String,
  message : String,
) -> Unit {
  self.log(Trace, module_name, message)
}

///|
pub async fn Logger::debug(
  self : Logger,
  module_name : String,
  message : String,
) -> Unit {
  self.log(Debug, module_name, message)
}

///|
pub async fn Logger::info(
  self : Logger,
  module_name : String,
  message : String,
) -> Unit {
  self.log(Info, module_name, message)
}

///|
pub async fn Logger::warn(
  self : Logger,
  module_name : String,
  message : String,
) -> Unit {
  self.log(Warn, module_name, message)
}

///|
pub async fn Logger::error(
  self : Logger,
  module_name : String,
  message : String,
) -> Unit {
  self.log(Error, module_name, message)
}

///|
pub async fn Logger::fatal(
  self : Logger,
  module_name : String,
  message : String,
) -> Unit {
  self.log(Fatal, module_name, message)
}
