///|
/// 任务类型。
pub(all) enum JobKind {
  Cron
  Interval
  Once
}

///|
pub fn JobKind::to_string(self : JobKind) -> String {
  match self {
    Cron => "cron"
    Interval => "interval"
    Once => "once"
  }
}

///|
pub fn JobKind::from_string(value : String) -> JobKind raise JobError {
  match value {
    "cron" => Cron
    "interval" => Interval
    "once" => Once
    _ => raise job_error("未知任务类型：\{value}")
  }
}

///|
/// 任务错误。
pub(all) suberror JobError {
  JobError(message~ : String)
}

///|
fn job_error(message : String) -> JobError {
  JobError::JobError(message~)
}

///|
/// 构造一个任务（跨包构造需要显式构造函数，字段默认私有）。
pub fn Job::new(
  id : String,
  name : String,
  kind : JobKind,
  spec : String,
  payload~ : String = "",
  window_json~ : String = "",
  enabled~ : Bool = true,
  next_fire_at~ : Double? = None,
  last_fired_at~ : Double? = None,
) -> Job {
  {
    id,
    name,
    kind,
    spec,
    payload,
    window_json,
    enabled,
    next_fire_at,
    last_fired_at,
  }
}

///|
/// 一个定时任务。
///
/// `spec` 的含义随 `kind` 变化：
/// - `cron`：五字段表达式
/// - `interval`：间隔秒数（字符串）
/// - `once`：触发时刻（epoch 毫秒，字符串）
///
/// `window_json` 为空表示无窗口限制。
pub struct Job {
  id : String
  name : String
  kind : JobKind
  spec : String
  payload : String
  window_json : String
  enabled : Bool
  next_fire_at : Double?
  last_fired_at : Double?
}

///|
pub fn Job::id(self : Job) -> String {
  self.id
}

///|
pub fn Job::name(self : Job) -> String {
  self.name
}

///|
pub fn Job::kind(self : Job) -> JobKind {
  self.kind
}

///|
pub fn Job::spec(self : Job) -> String {
  self.spec
}

///|
pub fn Job::payload(self : Job) -> String {
  self.payload
}

///|
pub fn Job::window_json(self : Job) -> String {
  self.window_json
}

///|
pub fn Job::enabled(self : Job) -> Bool {
  self.enabled
}

///|
pub fn Job::next_fire_at(self : Job) -> Double? {
  self.next_fire_at
}

///|
pub fn Job::last_fired_at(self : Job) -> Double? {
  self.last_fired_at
}

///|
/// 计算 `from_ms` 之后的下一次触发时刻。
///
/// - `cron`：`Cron::next_after`
/// - `interval`：`from_ms + interval * 1000`
/// - `once`：`spec` 里的时刻（已过返回 `None`）
///
/// 窗口不在这里判定——窗口是「到点后要不要真的投递」，由调度器决定。
pub fn Job::next_fire(
  self : Job,
  from_ms : Double,
  tz_offset_minutes : Int32,
) -> Double? raise JobError {
  match self.kind {
    Cron => {
      let cron = Cron::parse(self.spec) catch {
        _ => raise job_error("cron 表达式非法：\{self.spec}")
      }
      cron.next_after(from_ms, tz_offset_minutes)
    }
    Interval => {
      let seconds = parse_int(self.spec) catch {
        _ => raise job_error("间隔秒数非法：\{self.spec}")
      }
      guard seconds > 0 else {
        raise job_error("间隔必须 > 0：\{seconds}")
      }
      Some(from_ms + seconds.to_double() * 1000.0)
    }
    Once => {
      // epoch 毫秒超出 Int32 范围，用 `@json.parse` 按 Double 解析。
      let parsed = @json.parse(self.spec) catch {
        _ => raise job_error("触发时刻非法：\{self.spec}")
      }
      let at_ms = match parsed {
        Number(value, ..) => value
        _ => raise job_error("触发时刻必须是数字：\{self.spec}")
      }
      if at_ms > from_ms {
        Some(at_ms)
      } else {
        None
      }
    }
  }
}

///|
/// 到点后是否真的投递（窗口判定）。
pub fn Job::in_window(
  self : Job,
  at_ms : Double,
  tz_offset_minutes : Int32,
) -> Bool raise JobError {
  if self.window_json == "" {
    return true
  }
  let window = Window::parse(self.window_json) catch {
    _ => raise job_error("窗口 JSON 非法：\{self.window_json}")
  }
  window.contains(at_ms, tz_offset_minutes)
}
