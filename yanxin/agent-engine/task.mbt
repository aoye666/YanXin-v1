///|
/// 任务状态。
pub(all) enum TaskState {
  Pending
  Running
  Paused
  Done
  Failed
  Cancelled
}

///|
pub fn TaskState::to_string(self : TaskState) -> String {
  match self {
    Pending => "pending"
    Running => "running"
    Paused => "paused"
    Done => "done"
    Failed => "failed"
    Cancelled => "cancelled"
  }
}

///|
pub fn TaskState::from_string(value : String) -> TaskState raise TaskError {
  match value {
    "pending" => Pending
    "running" => Running
    "paused" => Paused
    "done" => Done
    "failed" => Failed
    "cancelled" => Cancelled
    _ => raise task_error("未知任务状态：\{value}")
  }
}

///|
/// 任务错误。
pub(all) suberror TaskError {
  TaskError(message~ : String)
}

///|
fn task_error(message : String) -> TaskError {
  TaskError::TaskError(message~)
}

///|
/// 状态机：判断能否从 `self` 转移到 `next`。
///
/// ```text
/// pending ──▶ running ──▶ done
///    │           │  ▲
///    │           ▼  │
///    │        paused
///    │           │
///    ▼           ▼
/// cancelled ◀────┘
///    ▲
///    └── running/paused 也可直接 failed / cancelled
/// ```
///
/// 终态（done / failed / cancelled）不能再转移。
pub fn TaskState::can_transition(self : TaskState, next : TaskState) -> Bool {
  match self {
    Pending => next is (Running | Cancelled)
    Running => next is (Paused | Done | Failed | Cancelled)
    Paused => next is (Running | Cancelled)
    Done | Failed | Cancelled => false
  }
}

///|
/// 是否已经是终态（done / failed / cancelled）。
pub fn TaskState::is_terminal(self : TaskState) -> Bool {
  match self {
    Done | Failed | Cancelled => true
    Pending | Running | Paused => false
  }
}

///|
/// 一个任务：Agent × 工作区 × 状态 × 运行记录 × 产物。
pub struct Task {
  id : String
  agent_id : String
  session_id : String?
  title : String
  state : TaskState
  workspace : String
}

///|
pub fn Task::id(self : Task) -> String {
  self.id
}

///|
pub fn Task::agent_id(self : Task) -> String {
  self.agent_id
}

///|
pub fn Task::session_id(self : Task) -> String? {
  self.session_id
}

///|
pub fn Task::title(self : Task) -> String {
  self.title
}

///|
pub fn Task::state(self : Task) -> TaskState {
  self.state
}

///|
pub fn Task::workspace(self : Task) -> String {
  self.workspace
}

///|
/// 创建任务（初始 `pending`）。
pub fn Task::create(
  db : @storage.Db,
  agent_id : String,
  session_id : String?,
  title : String,
  workspace : String,
) -> Task raise TaskError {
  let now = @env.now()
  let id = "task-" + now.to_string()
  let session_sql = match session_id {
    Some(value) => "'" + escape_sql(value) + "'"
    None => "NULL"
  }
  let sql = "INSERT INTO tasks (id, agent_id, session_id, title, state, workspace, created_at, updated_at)" +
    " VALUES ('" +
    escape_sql(id) +
    "', '" +
    escape_sql(agent_id) +
    "', " +
    session_sql +
    ", '" +
    escape_sql(title) +
    "', 'pending', '" +
    escape_sql(workspace) +
    "', " +
    now.to_string() +
    ", " +
    now.to_string() +
    ")"
  db.exec(sql) catch {
    @storage.SqliteError::SqliteError(message~) =>
      raise task_error("创建任务失败：\{message}")
    _ => raise task_error("创建任务失败")
  }
  { id, agent_id, session_id, title, state: Pending, workspace, }
}

///|
/// 按 id 查任务；不存在返回 `None`。
pub fn Task::find(db : @storage.Db, id : String) -> Task? raise TaskError {
  let sql = "SELECT id, agent_id, session_id, title, state, workspace FROM tasks" +
    " WHERE id = '" +
    escape_sql(id) +
    "' LIMIT 1"
  let row = db.query_row(sql) catch {
    @storage.SqliteError::SqliteError(message~) =>
      raise task_error("查询任务失败：\{message}")
    _ => raise task_error("查询任务失败")
  }
  match row {
    Some(value) => {
      let state = TaskState::from_string(value.get_text(4)) catch {
        _ => raise task_error("任务状态损坏：\{value.get_text(4)}")
      }
      let session_id = if value.is_null(2) {
        None
      } else {
        Some(value.get_text(2))
      }
      Some({
        id: value.get_text(0),
        agent_id: value.get_text(1),
        session_id,
        title: value.get_text(3),
        state,
        workspace: value.get_text(5),
      })
    }
    None => None
  }
}

///|
/// 转移任务状态；非法转移报错。
pub fn Task::transition(
  db : @storage.Db,
  id : String,
  next : TaskState,
) -> Unit raise TaskError {
  let task = match Task::find(db, id) {
    Some(value) => value
    None => raise task_error("任务不存在：\{id}")
  }
  guard task.state.can_transition(next) else {
    raise task_error(
      "非法状态转移：\{task.state.to_string()} → \{next.to_string()}",
    )
  }
  let now = @env.now()
  db.exec(
    "UPDATE tasks SET state = '" +
    next.to_string() +
    "', updated_at = " +
    now.to_string() +
    " WHERE id = '" +
    escape_sql(id) +
    "'",
  ) catch {
    @storage.SqliteError::SqliteError(message~) =>
      raise task_error("更新任务状态失败：\{message}")
    _ => raise task_error("更新任务状态失败")
  }
}

///|
/// 中断（暂停）正在运行的任务：`running → paused`。
///
/// 已经结束（终态）或还没开始的任务没有可中断的东西，报错。
pub fn Task::pause(db : @storage.Db, id : String) -> Unit raise TaskError {
  let task = match Task::find(db, id) {
    Some(value) => value
    None => raise task_error("任务不存在：\{id}")
  }
  guard task.state.can_transition(Paused) else {
    raise task_error("任务当前状态不能暂停：\{task.state.to_string()}")
  }
  Task::transition(db, id, Paused)
}

///|
/// 恢复被暂停的任务：`paused → running`。
pub fn Task::resume(db : @storage.Db, id : String) -> Unit raise TaskError {
  let task = match Task::find(db, id) {
    Some(value) => value
    None => raise task_error("任务不存在：\{id}")
  }
  guard task.state.can_transition(Running) else {
    raise task_error("任务当前状态不能恢复：\{task.state.to_string()}")
  }
  Task::transition(db, id, Running)
}

///|
/// 取消任务（唯一的取消入口，带状态校验）。
///
/// `pending / running / paused` 都能取消，终态（done / failed / cancelled）
/// 报错——调用方据此判断「是不是真的取消掉了一个还活着的任务」。
/// 返回取消前的状态，便于上层决定要不要给正在跑的循环/子进程发中断。
pub fn Task::cancel(db : @storage.Db, id : String) -> TaskState raise TaskError {
  let task = match Task::find(db, id) {
    Some(value) => value
    None => raise task_error("任务不存在：\{id}")
  }
  guard task.state.can_transition(Cancelled) else {
    raise task_error(
      "任务已终止，不能取消：\{task.state.to_string()}",
    )
  }
  Task::transition(db, id, Cancelled)
  task.state
}

///|
/// 记一次运行开始，返回 `task_runs.id`。
pub fn Task::start_run(
  db : @storage.Db,
  task_id : String,
  attempt : Int32,
) -> Int64 raise TaskError {
  let now = @env.now()
  let sql = "INSERT INTO task_runs (task_id, attempt, started_at, finished_at, exit_code, summary)" +
    " VALUES ('" +
    escape_sql(task_id) +
    "', " +
    attempt.to_string() +
    ", " +
    now.to_string() +
    ", NULL, NULL, NULL)"
  db.exec(sql) catch {
    @storage.SqliteError::SqliteError(message~) =>
      raise task_error("记录运行开始失败：\{message}")
    _ => raise task_error("记录运行开始失败")
  }
  db.last_insert_rowid()
}

///|
/// 记一次运行结束。
pub fn Task::finish_run(
  db : @storage.Db,
  run_id : Int64,
  exit_code : Int32,
  summary : String,
) -> Unit raise TaskError {
  let now = @env.now()
  db.exec(
    "UPDATE task_runs SET finished_at = " +
    now.to_string() +
    ", exit_code = " +
    exit_code.to_string() +
    ", summary = '" +
    escape_sql(summary) +
    "' WHERE id = " +
    run_id.to_string(),
  ) catch {
    @storage.SqliteError::SqliteError(message~) =>
      raise task_error("记录运行结束失败：\{message}")
    _ => raise task_error("记录运行结束失败")
  }
}
