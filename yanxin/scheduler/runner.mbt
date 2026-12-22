///|
/// 调度器：从数据库加载任务，到点触发回调。
///
/// 轮询间隔默认 1 秒（个人服务规模可接受）；触发后立即更新 `next_fire_at`，
/// 保证「到点只触发一次」。
pub struct Scheduler {
  db : @storage.Db
  tz_offset_minutes : Int32
}

///|
pub fn Scheduler::new(
  db : @storage.Db,
  tz_offset_minutes~ : Int32 = 480,
) -> Scheduler {
  { db, tz_offset_minutes, }
}

///|
pub fn Scheduler::tz_offset_minutes(self : Scheduler) -> Int32 {
  self.tz_offset_minutes
}

///|
/// 触发回调：允许 `async` 与 `raise`。
///
/// 单个任务失败**不会**中断调度循环：失败会被记成 `failed` 并通过 `on_event`
/// 上报；但**取消**（task group 取消 / 进程收尾）照常向上传播，循环随即退出。
pub type FireHandler = async (Job) -> Unit

///|
/// 一次到点处理的结果。
pub(all) enum RunStatus {
  /// 到点、在窗口内，回调成功返回。
  Fired
  /// 到点但不在窗口内：跳过，不投递。
  Skipped
  /// 到点、在窗口内，但回调失败 / 超时 / 窗口配置非法。
  Failed
}

///|
pub fn RunStatus::to_string(self : RunStatus) -> String {
  match self {
    Fired => "fired"
    Skipped => "skipped"
    Failed => "failed"
  }
}

///|
pub fn RunStatus::from_string(value : String) -> RunStatus {
  match value {
    "fired" => Fired
    "skipped" => Skipped
    _ => Failed
  }
}

///|
/// 一次调度事件（供调用方接日志 / 推送；与 `scheduled_job_runs` 落库一一对应）。
pub(all) enum JobEvent {
  /// 到点且在窗口内，回调成功返回。
  Fired(job~ : Job, at_ms~ : Double)
  /// 到点但不在窗口内：跳过，不投递。
  Skipped(job~ : Job, at_ms~ : Double)
  /// 到点但处理失败（回调报错 / 超时 / 窗口或 spec 非法）。
  Failed(job~ : Job, at_ms~ : Double, message~ : String)
  /// 整轮加载任务失败（本轮什么都不做，下一轮重试）。
  LoadFailed(message~ : String)
}

///|
/// 一次调度尝试的落库记录（对应 `scheduled_job_runs` 一行）。
pub struct JobRun {
  id : Int64
  job_id : String
  status : RunStatus
  at_ms : Double
  detail : String
}

///|
pub fn JobRun::id(self : JobRun) -> Int64 {
  self.id
}

///|
pub fn JobRun::job_id(self : JobRun) -> String {
  self.job_id
}

///|
pub fn JobRun::status(self : JobRun) -> RunStatus {
  self.status
}

///|
pub fn JobRun::at_ms(self : JobRun) -> Double {
  self.at_ms
}

///|
pub fn JobRun::detail(self : JobRun) -> String {
  self.detail
}

///|
fn row_to_job(row : @storage.Row) -> Job raise JobError {
  let kind = JobKind::from_string(row.get_text(2)) catch {
    _ => raise job_error("任务类型损坏：\{row.get_text(2)}")
  }
  let next_fire_at = if row.is_null(7) {
    None
  } else {
    Some(row.get_int(7).to_double())
  }
  let last_fired_at = if row.is_null(8) {
    None
  } else {
    Some(row.get_int(8).to_double())
  }
  {
    id: row.get_text(0),
    name: row.get_text(1),
    kind,
    spec: row.get_text(3),
    payload: row.get_text(4),
    window_json: row.get_text(5),
    enabled: row.get_int(6) != 0L,
    next_fire_at,
    last_fired_at,
  }
}

///|
/// 把存储层错误包成 `JobError`（前缀 + 原始 message）。
fn sql_error(prefix : String, err : Error) -> JobError {
  match err {
    @storage.SqliteError::SqliteError(message~) =>
      job_error(prefix + "：" + message)
    _ => job_error(prefix)
  }
}

///|
/// 加载所有**启用**的任务。
pub fn Scheduler::load(self : Scheduler) -> Array[Job] raise JobError {
  let rows = self.db.query_rows(
    "SELECT id, name, kind, spec, payload, window_json, enabled, next_fire_at, last_fired_at" +
    " FROM scheduled_jobs WHERE enabled = 1 ORDER BY id ASC",
  ) catch {
    err => raise sql_error("加载任务失败", err)
  }
  let jobs : Array[Job] = []
  for row in rows {
    jobs.push(row_to_job(row))
  }
  jobs
}

///|
/// 保存任务（插入或更新）；`next_fire_at` 由调用方算好。
pub fn Scheduler::save(self : Scheduler, job : Job) -> Unit raise JobError {
  let now = @env.now()
  let next_sql = match job.next_fire_at() {
    Some(value) => value.to_int64().to_string()
    None => "NULL"
  }
  let last_sql = match job.last_fired_at() {
    Some(value) => value.to_int64().to_string()
    None => "NULL"
  }
  let sql = "INSERT OR REPLACE INTO scheduled_jobs" +
    " (id, name, kind, spec, payload, window_json, enabled, next_fire_at, last_fired_at, created_at, updated_at)" +
    " VALUES ('" +
    escape_sql(job.id()) +
    "', '" +
    escape_sql(job.name()) +
    "', '" +
    job.kind().to_string() +
    "', '" +
    escape_sql(job.spec()) +
    "', '" +
    escape_sql(job.payload()) +
    "', '" +
    escape_sql(job.window_json()) +
    "', " +
    (if job.enabled() { "1" } else { "0" }) +
    ", " +
    next_sql +
    ", " +
    last_sql +
    ", " +
    now.to_string() +
    ", " +
    now.to_string() +
    ")"
  self.db.exec(sql) catch {
    err => raise sql_error("保存任务失败", err)
  }
}

///|
/// 删除任务（连同它的调度尝试记录）。
pub fn Scheduler::delete(self : Scheduler, id : String) -> Unit raise JobError {
  self.db.exec("DELETE FROM scheduled_jobs WHERE id = '" + escape_sql(id) + "'") catch {
    err => raise sql_error("删除任务失败", err)
  }
  self.db.exec(
    "DELETE FROM scheduled_job_runs WHERE job_id = '" + escape_sql(id) + "'",
  ) catch {
    _ => ()
  }
}

///|
/// 幂等自迁移：外部直接 `run` / `tick` 时不必先手工跑迁移。
///
/// 迁移按 `name` 判重（`foundation/storage`），和宿主进程自己的迁移列表共存。
pub fn Scheduler::ensure_schema(self : Scheduler) -> Unit raise JobError {
  @storage.migrate(self.db, [scheduler_migration(), scheduler_runs_migration()]) catch {
    err => raise sql_error("调度器迁移失败", err)
  }
}

///|
/// 只更新 `next_fire_at`（**不算触发过**）：用于「第一次算下一次」与「窗口外跳过」。
fn mark_next(
  scheduler : Scheduler,
  job : Job,
  next_at : Double?,
) -> Unit raise JobError {
  let next_sql = match next_at {
    Some(value) => value.to_int64().to_string()
    None => "NULL"
  }
  scheduler.db.exec(
    "UPDATE scheduled_jobs SET next_fire_at = " +
    next_sql +
    ", updated_at = " +
    @env.now().to_string() +
    " WHERE id = '" +
    escape_sql(job.id()) +
    "'",
  ) catch {
    err => raise sql_error("更新下次触发时间失败", err)
  }
}

///|
/// 更新 `next_fire_at` 与 `last_fired_at`（**投递过**：成功或失败都算）。
fn mark_fired(
  scheduler : Scheduler,
  job : Job,
  fired_at : Double,
  next_at : Double?,
) -> Unit raise JobError {
  let next_sql = match next_at {
    Some(value) => value.to_int64().to_string()
    None => "NULL"
  }
  scheduler.db.exec(
    "UPDATE scheduled_jobs SET last_fired_at = " +
    fired_at.to_int64().to_string() +
    ", next_fire_at = " +
    next_sql +
    ", updated_at = " +
    @env.now().to_string() +
    " WHERE id = '" +
    escape_sql(job.id()) +
    "'",
  ) catch {
    err => raise sql_error("更新触发时间失败", err)
  }
}

///|
/// 落一条调度尝试记录（`fired` / `skipped` / `failed`）。
///
/// `detail` 只放错误摘要，**不放 payload 正文**。
pub fn Scheduler::record_run(
  self : Scheduler,
  job_id : String,
  status : RunStatus,
  at_ms : Double,
  detail~ : String = "",
) -> Unit raise JobError {
  self.db.exec(
    "INSERT INTO scheduled_job_runs (job_id, status, at_ms, detail) VALUES ('" +
    escape_sql(job_id) +
    "', '" +
    status.to_string() +
    "', " +
    at_ms.to_int64().to_string() +
    ", '" +
    escape_sql(detail) +
    "')",
  ) catch {
    err => raise sql_error("写入调度记录失败", err)
  }
}

///|
/// 读调度尝试记录（按时间倒序，最新在前）。`job_id` 为空表示全部任务。
pub fn Scheduler::runs(
  self : Scheduler,
  job_id~ : String = "",
  limit~ : Int32 = 50,
) -> Array[JobRun] raise JobError {
  let mut sql = "SELECT id, job_id, status, at_ms, detail FROM scheduled_job_runs"
  if job_id != "" {
    sql = sql + " WHERE job_id = '" + escape_sql(job_id) + "'"
  }
  sql = sql +
    " ORDER BY at_ms DESC, id DESC LIMIT " +
    (if limit <= 0 { 50 } else { limit }).to_string()
  let rows = self.db.query_rows(sql) catch {
    err => raise sql_error("读取调度记录失败", err)
  }
  let runs : Array[JobRun] = []
  for row in rows {
    runs.push({
      id: row.get_int(0),
      job_id: row.get_text(1),
      status: RunStatus::from_string(row.get_text(2)),
      at_ms: row.get_int(3).to_double(),
      detail: row.get_text(4),
    })
  }
  runs
}

///|
/// 每个任务只保留最近 `keep` 条调度记录，返回删掉的行数。
///
/// 分钟级 cron 一年能写 50 万行；`run` 每隔若干轮调一次，防止表无限膨胀。
pub fn Scheduler::prune_runs(
  self : Scheduler,
  keep~ : Int32 = 200,
) -> Int32 raise JobError {
  guard keep > 0 else { raise job_error("保留条数必须 > 0") }
  let ids = self.db.query_rows("SELECT DISTINCT job_id FROM scheduled_job_runs") catch {
    err => raise sql_error("读取调度记录失败", err)
  }
  let mut deleted = 0
  for row in ids {
    let job_id = escape_sql(row.get_text(0))
    let sql = "DELETE FROM scheduled_job_runs WHERE job_id = '" +
      job_id +
      "' AND id NOT IN (SELECT id FROM scheduled_job_runs WHERE job_id = '" +
      job_id +
      "' ORDER BY at_ms DESC, id DESC LIMIT " +
      keep.to_string() +
      ")"
    self.db.exec(sql) catch {
      err => raise sql_error("清理调度记录失败", err)
    }
    deleted = deleted + self.db.changes()
  }
  deleted
}

///|
/// 触发一次回调的结果。
priv enum FireOutcome {
  Delivered
  Failed(String)
  TimedOut
  Cancelled
}

///|
/// 调一次回调：捕获业务失败，但**不吞取消**。
///
/// 取消信号（task group 取消）目前仍以错误形式穿过 `catch`；靠
/// `is_being_cancelled` 把它和「任务自己失败」区分开——否则被取消的循环
/// 会继续跑，变成关不掉的调度器。
async fn fire(
  job : Job,
  on_fire : FireHandler,
  timeout_ms : Int32,
) -> FireOutcome {
  let run = async fn() -> Result[Unit, Error] {
    try {
      on_fire(job)
      Ok(())
    } catch {
      err => Err(err)
    }
  }
  let outcome : Result[Unit, Error]? = if timeout_ms > 0 {
    @async.with_timeout_opt(timeout_ms, run)
  } else {
    Some(run())
  }
  match outcome {
    Some(Ok(_)) => Delivered
    Some(Err(err)) =>
      if @async.is_being_cancelled() {
        Cancelled
      } else {
        Failed(describe_error(err))
      }
    None => if @async.is_being_cancelled() { Cancelled } else { TimedOut }
  }
}

///|
/// 把错误转成一句可读的话（调度器只认识自己的几种错误，其余给构造路径）。
fn describe_error(err : Error) -> String {
  match err {
    JobError::JobError(message~) => message
    CronError::CronError(message~) => message
    WindowError::WindowError(message~) => message
    @storage.SqliteError::SqliteError(message~) => message
    _ => "\{err}"
  }
}

///|
/// 处理一轮：加载任务，把到点的任务按窗口判定投递 / 跳过 / 记失败。
///
/// `now_ms` 由调用方给（测试可注入，不依赖真实时间）。
///
/// 语义：
/// - 到点且在窗口内 → 调 `on_fire`；成功记 `fired`，失败 / 超时记 `failed`；
/// - 到点但不在窗口内 → **不投递**，记 `skipped`，只推进 `next_fire_at`
///   （不动 `last_fired_at`——没投递过就是没投递过）；
/// - `next_fire_at` 为空（从没算过）→ 只算一次并落库，不算触发。
///
/// 无论哪种结果都会推进 `next_fire_at`（从 `now_ms` 起算，不补触发历史），
/// 所以同一个任务不会被反复处理。回调失败不会影响其它任务。
pub async fn Scheduler::tick(
  self : Scheduler,
  now_ms : Double,
  on_fire : FireHandler,
  fire_timeout_ms~ : Int32 = 0,
  on_event~ : (JobEvent) -> Unit = fn(_) {  },
) -> Unit {
  let jobs = self.load() catch {
    err => {
      on_event(JobEvent::LoadFailed(message=describe_error(err)))
      return
    }
  }
  for job in jobs {
    let next_at = match job.next_fire_at() {
      Some(value) => value
      None => {
        // 从没算过下一次：只落 next_fire_at，不算「触发过」。
        let computed = job.next_fire(now_ms, self.tz_offset_minutes) catch {
          _ => None
        }
        if computed is Some(_) {
          mark_next(self, job, computed) catch {
            _ => ()
          }
        }
        continue
      }
    }
    guard next_at <= now_ms else { continue }
    // 窗口判定：非法窗口不是「窗口外」，而是配置错误——按失败记，不投递。
    let window : Result[Bool, Error] = Ok(
      job.in_window(now_ms, self.tz_offset_minutes),
    ) catch {
      err => Err(err)
    }
    let in_window = match window {
      Ok(value) => value
      Err(err) => {
        self.finish(
          job,
          now_ms,
          RunStatus::Failed,
          describe_error(err),
          on_event~,
        )
        continue
      }
    }
    if !in_window {
      self.finish(job, now_ms, RunStatus::Skipped, "窗口外", on_event~)
      continue
    }
    match fire(job, on_fire, fire_timeout_ms) {
      FireOutcome::Delivered =>
        self.finish(job, now_ms, RunStatus::Fired, "", on_event~)
      FireOutcome::Failed(message) =>
        self.finish(job, now_ms, RunStatus::Failed, message, on_event~)
      FireOutcome::TimedOut =>
        self.finish(
          job,
          now_ms,
          RunStatus::Failed,
          "回调超时（\{fire_timeout_ms} ms）",
          on_event~,
        )
      FireOutcome::Cancelled => return
    }
  }
}

///|
/// 收尾一个到点任务：推进 `next_fire_at`、落调度记录、上报事件。
///
/// 落库失败只上报不抛——单条记录写不进去不该拖垮整轮调度。
fn Scheduler::finish(
  self : Scheduler,
  job : Job,
  now_ms : Double,
  status : RunStatus,
  detail : String,
  on_event~ : (JobEvent) -> Unit,
) -> Unit {
  let next = job.next_fire(now_ms, self.tz_offset_minutes) catch {
    err => {
      // spec 非法（如 cron 写坏）：没法算下一次，置空并记下原因。
      let message = describe_error(err)
      mark_fired(self, job, now_ms, None) catch {
        _ => ()
      }
      self.record_run(job.id(), RunStatus::Failed, now_ms, detail=message) catch {
        _ => ()
      }
      on_event(JobEvent::Failed(job~, at_ms=now_ms, message~))
      return
    }
  }
  if status is RunStatus::Skipped {
    mark_next(self, job, next) catch {
      _ => ()
    }
  } else {
    mark_fired(self, job, now_ms, next) catch {
      _ => ()
    }
  }
  self.record_run(job.id(), status, now_ms, detail~) catch {
    _ => ()
  }
  match status {
    RunStatus::Fired => on_event(JobEvent::Fired(job~, at_ms=now_ms))
    RunStatus::Skipped => on_event(JobEvent::Skipped(job~, at_ms=now_ms))
    RunStatus::Failed =>
      on_event(JobEvent::Failed(job~, at_ms=now_ms, message=detail))
  }
}

///|
/// 每隔多少轮清理一次调度记录（默认 1 秒一轮 → 约 10 分钟一次）。
const PRUNE_EVERY_ROUNDS : Int32 = 600

///|
/// 调度循环：到点触发 `on_fire`，直到被取消或 `stop()` 返回 true。
///
/// 安全启动语义（调用方只需要 `Scheduler::spawn` 或在任务组里 `spawn_bg`）：
/// - 启动时自迁移（`ensure_schema`），不依赖宿主先跑过迁移；
/// - 单任务失败 / 超时**不影响**其它任务，也不中断循环；
/// - 取消照常向上传播：`stop()`、`is_being_cancelled()` 或回调里的取消都会让循环退出；
/// - `poll_interval_ms` 至少 1 ms（不会忙等）；`fire_timeout_ms` 为 0 表示不限时。
pub async fn Scheduler::run(
  self : Scheduler,
  on_fire : FireHandler,
  poll_interval_ms~ : Int32 = 1000,
  fire_timeout_ms~ : Int32 = 0,
  stop~ : () -> Bool = fn() { false },
  on_event~ : (JobEvent) -> Unit = fn(_) {  },
) -> Unit {
  let interval = if poll_interval_ms < 1 { 1 } else { poll_interval_ms }
  let schema_error : String? = try {
    self.ensure_schema()
    None
  } catch {
    err => Some(describe_error(err))
  }
  match schema_error {
    Some(message) => on_event(JobEvent::LoadFailed(message~))
    None => ()
  }
  let mut round = 0
  for ;; {
    if stop() || @async.is_being_cancelled() {
      return
    }
    self.tick(@env.now().to_double(), on_fire, fire_timeout_ms~, on_event~)
    round = round + 1
    if round % PRUNE_EVERY_ROUNDS == 0 {
      let _ = self.prune_runs() catch { _ => 0 }
    }
    if stop() || @async.is_being_cancelled() {
      return
    }
    @async.sleep(interval)
  }
}

///|
/// 在任务组里后台启动调度循环，返回可 `cancel()` 的任务句柄。
///
/// `no_wait=true`：循环永不自然结束，任务组不能在退出时等它；
/// 组退出时任务被取消，`run` 会在下一个检查点干净退出。
pub fn[G] Scheduler::spawn(
  self : Scheduler,
  group : @async.TaskGroup[G],
  on_fire : FireHandler,
  poll_interval_ms~ : Int32 = 1000,
  fire_timeout_ms~ : Int32 = 0,
  stop~ : () -> Bool = fn() { false },
  on_event~ : (JobEvent) -> Unit = fn(_) {  },
) -> @async.Task[Unit] {
  group.spawn(
    () => {
      self.run(on_fire, poll_interval_ms~, fire_timeout_ms~, stop~, on_event~)
    },
    no_wait=true,
  )
}

///|
/// 转义 SQL 字符串字面量里的单引号。
fn escape_sql(value : String) -> String {
  value.replace_all(old="'", new="''")
}
