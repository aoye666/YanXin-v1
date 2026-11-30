///|
/// 调度器：从数据库加载任务，到点触发回调。
///
/// 轮询间隔 1 秒（个人服务规模可接受）；触发后立即更新 `next_fire_at`，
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
/// 加载所有**启用**的任务。
pub fn Scheduler::load(self : Scheduler) -> Array[Job] raise JobError {
  let rows = self.db.query_rows(
    "SELECT id, name, kind, spec, payload, window_json, enabled, next_fire_at, last_fired_at" +
    " FROM scheduled_jobs WHERE enabled = 1 ORDER BY id ASC",
  ) catch {
    @storage.SqliteError::SqliteError(message~) =>
      raise job_error("加载任务失败：\{message}")
    _ => raise job_error("加载任务失败")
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
    @storage.SqliteError::SqliteError(message~) =>
      raise job_error("保存任务失败：\{message}")
    _ => raise job_error("保存任务失败")
  }
}

///|
/// 删除任务。
pub fn Scheduler::delete(self : Scheduler, id : String) -> Unit raise JobError {
  self.db.exec("DELETE FROM scheduled_jobs WHERE id = '" + escape_sql(id) + "'") catch {
    @storage.SqliteError::SqliteError(message~) =>
      raise job_error("删除任务失败：\{message}")
    _ => raise job_error("删除任务失败")
  }
}

///|
/// 只更新 `next_fire_at` 与 `last_fired_at`（触发后调用，避免整行重写）。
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
    " WHERE id = '" +
    escape_sql(job.id()) +
    "'",
  ) catch {
    @storage.SqliteError::SqliteError(message~) =>
      raise job_error("更新触发时间失败：\{message}")
    _ => raise job_error("更新触发时间失败")
  }
}

///|
/// 调度循环：到点触发 `on_fire`，直到 task group 取消。
///
/// 单任务失败**不影响**其它任务（每次触发都独立 catch）。
/// 到点但不在窗口内时**跳过**（不调 `on_fire`），但仍推进 `next_fire_at`。
pub async fn Scheduler::run(
  self : Scheduler,
  on_fire : (Job) -> Unit,
  poll_interval_ms~ : Int32 = 1000,
) -> Unit {
  for ;; {
    let now = @env.now().to_double()
    let jobs = self.load() catch { _ => [] }
    for job in jobs {
      let next_at = match job.next_fire_at() {
        Some(value) => value
        None => {
          // 没算过 next_fire_at：用 now 作为起点算一次
          let computed = job.next_fire(now, self.tz_offset_minutes) catch {
            _ => None
          }
          match computed {
            Some(value) => {
              mark_fired(self, job, now, Some(value)) catch {
                _ => ()
              }
              continue
            }
            None => continue
          }
        }
      }
      guard next_at <= now else { continue }
      let in_window = job.in_window(now, self.tz_offset_minutes) catch {
        _ => false
      }
      if in_window {
        on_fire(job)
      }
      // 推进下一次触发（从当前时刻算，避免补触发历史）
      let next = job.next_fire(now, self.tz_offset_minutes) catch { _ => None }
      mark_fired(self, job, now, next) catch {
        _ => ()
      }
    }
    @async.sleep(poll_interval_ms)
  }
}

///|
/// 转义 SQL 字符串字面量里的单引号。
fn escape_sql(value : String) -> String {
  value.replace_all(old="'", new="''")
}
