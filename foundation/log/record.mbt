///|
/// 一条结构化日志记录。字段按 spec 的日志字段表组织；空字段也保留，方便下游按列消费。
pub struct LogRecord {
  timestamp : String
  level : LogLevel
  process : String
  pid : Int32?
  agent_id : String
  task_id : String
  session_id : String
  trace_id : String
  span_id : String
  plugin_id : String
  module_name : String
  category : String
  event : String
  message : String
  error_code : String
  duration_ms : Int64?
  metadata : Json
}

///|
pub fn LogRecord::new(
  level~ : LogLevel,
  module_name~ : String,
  message~ : String,
  category~ : String = "",
  process~ : String = "",
  pid~ : Int32? = None,
  agent_id~ : String = "",
  task_id~ : String = "",
  session_id~ : String = "",
  trace_id~ : String = "",
  span_id~ : String = "",
  plugin_id~ : String = "",
  event~ : String = "",
  error_code~ : String = "",
  duration_ms~ : Int64? = None,
  metadata~ : Json = Json::null(),
) -> LogRecord {
  LogRecord::{
    timestamp: @env.now().to_string(),
    level,
    process,
    pid,
    agent_id,
    task_id,
    session_id,
    trace_id,
    span_id,
    plugin_id,
    module_name,
    category,
    event,
    message,
    error_code,
    duration_ms,
    metadata,
  }
}

///|
fn optional_int(value : Int32?) -> Json {
  match value {
    Some(v) => Json::number(v.to_double())
    None => Json::null()
  }
}

///|
fn optional_int64(value : Int64?) -> Json {
  match value {
    Some(v) => Json::number(v.to_double())
    None => Json::null()
  }
}

///|
pub fn LogRecord::to_json(self : LogRecord) -> Json {
  Json::object({
    "timestamp": Json::string(self.timestamp),
    "level": Json::string(self.level.to_string()),
    "process": Json::string(self.process),
    "pid": optional_int(self.pid),
    "agent_id": Json::string(self.agent_id),
    "task_id": Json::string(self.task_id),
    "session_id": Json::string(self.session_id),
    "trace_id": Json::string(self.trace_id),
    "span_id": Json::string(self.span_id),
    "plugin_id": Json::string(self.plugin_id),
    "module": Json::string(self.module_name),
    "category": Json::string(self.category),
    "event": Json::string(self.event),
    "message": Json::string(self.message),
    "error_code": Json::string(self.error_code),
    "duration_ms": optional_int64(self.duration_ms),
    "metadata": self.metadata,
  })
}

///|
pub fn LogRecord::to_jsonl(self : LogRecord) -> String {
  self.to_json().stringify()
}
